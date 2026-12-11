"""Decode YOLOv8-style ONNX outputs into normalized axis-aligned boxes."""

from __future__ import annotations

from typing import Any, Optional

import numpy as np


def _nms_xyxy(boxes: np.ndarray, scores: np.ndarray, iou_thresh: float) -> list[int]:
    """Greedy NMS. boxes are xyxy in pixel space for a square imgsz canvas."""
    if boxes.size == 0:
        return []
    x1, y1, x2, y2 = boxes.T
    areas = np.maximum(0.0, x2 - x1) * np.maximum(0.0, y2 - y1)
    order = scores.argsort()[::-1]
    keep: list[int] = []
    while order.size > 0:
        i = int(order[0])
        keep.append(i)
        if order.size == 1:
            break
        rest = order[1:]
        xx1 = np.maximum(x1[i], x1[rest])
        yy1 = np.maximum(y1[i], y1[rest])
        xx2 = np.minimum(x2[i], x2[rest])
        yy2 = np.minimum(y2[i], y2[rest])
        inter = np.maximum(0.0, xx2 - xx1) * np.maximum(0.0, yy2 - yy1)
        union = areas[i] + areas[rest] - inter
        iou = np.where(union > 0, inter / union, 0.0)
        order = rest[iou <= iou_thresh]
    return keep


def decode_yolo_output(
    tensor: np.ndarray,
    imgsz: int,
    conf_thresh: float = 0.25,
    iou_thresh: float = 0.45,
    class_names: Optional[list[str]] = None,
) -> list[dict[str, Any]]:
    """
    Decode Ultralytics YOLOv8 ONNX output to normalized detections.

    Expected tensor shapes (batch stripped if present):
      - (4 + nc, N)  e.g. (9, 8400) for nc=5
      - (N, 4 + nc)

    Returns list of {x,y,w,h,score,classId,label} with xywh in 0–1 of the
    resized square used for inference (imgsz×imgsz).
    """
    arr = np.asarray(tensor, dtype=np.float32)
    if arr.ndim == 3:
        arr = arr[0]
    if arr.ndim != 2:
        raise ValueError(f"unexpected YOLO output ndim={arr.ndim} shape={arr.shape}")

    # Prefer channels-first (4+nc, N) used by Ultralytics export.
    if arr.shape[0] < arr.shape[1] and arr.shape[0] <= 64:
        pred = arr.T  # (N, 4+nc)
    else:
        pred = arr

    if pred.shape[1] < 5:
        raise ValueError(f"unexpected YOLO feature dim={pred.shape[1]}")

    boxes_cxcywh = pred[:, :4]
    cls_scores = pred[:, 4:]
    class_ids = np.argmax(cls_scores, axis=1)
    scores = cls_scores[np.arange(cls_scores.shape[0]), class_ids]

    mask = scores >= conf_thresh
    if not np.any(mask):
        return []

    boxes_cxcywh = boxes_cxcywh[mask]
    scores = scores[mask]
    class_ids = class_ids[mask]

    cx, cy, w, h = boxes_cxcywh.T
    x1 = cx - w / 2.0
    y1 = cy - h / 2.0
    x2 = cx + w / 2.0
    y2 = cy + h / 2.0
    xyxy = np.stack([x1, y1, x2, y2], axis=1)

    # Clamp to canvas; Ultralytics ONNX usually emits pixel coords in imgsz space.
    # If values look normalized (<~2), scale up.
    if float(np.percentile(np.abs(xyxy), 95)) <= 2.0:
        xyxy = xyxy * float(imgsz)

    xyxy[:, 0] = np.clip(xyxy[:, 0], 0, imgsz)
    xyxy[:, 1] = np.clip(xyxy[:, 1], 0, imgsz)
    xyxy[:, 2] = np.clip(xyxy[:, 2], 0, imgsz)
    xyxy[:, 3] = np.clip(xyxy[:, 3], 0, imgsz)

    keep = _nms_xyxy(xyxy, scores, iou_thresh)
    names = class_names or [str(i) for i in range(int(cls_scores.shape[1]))]

    detections: list[dict[str, Any]] = []
    for i in keep:
        x1_, y1_, x2_, y2_ = xyxy[i]
        bw = max(0.0, float(x2_ - x1_))
        bh = max(0.0, float(y2_ - y1_))
        cid = int(class_ids[i])
        detections.append(
            {
                "x": float(x1_) / imgsz,
                "y": float(y1_) / imgsz,
                "w": bw / imgsz,
                "h": bh / imgsz,
                "score": float(scores[i]),
                "classId": cid,
                "label": names[cid] if 0 <= cid < len(names) else str(cid),
            }
        )
    return detections
