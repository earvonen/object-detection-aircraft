"""KServe V2 infer helpers for the aircraft detector (OVMS / ONNX)."""

from __future__ import annotations

import os
import re
from pathlib import Path
from typing import Any, Optional

import numpy as np
import requests
from PIL import Image


def load_image_chw(path: Path, size: int) -> list:
    """Load image as NCHW FP32 list in [0, 1], resized to size×size."""
    img = Image.open(path).convert("RGB").resize((size, size))
    arr = np.asarray(img).astype("float32") / 255.0
    chw = np.transpose(arr, (2, 0, 1))
    return chw.reshape(1, 3, size, size).tolist()


def resolve_imgsz(
    endpoint: str,
    model_name: str,
    headers: dict[str, str],
    override: Optional[int] = None,
    timeout: float = 30.0,
) -> int:
    """Read H=W from V2 model metadata; fall back to override or 640."""
    if override is not None:
        return override
    meta_url = endpoint.rstrip("/")
    if meta_url.endswith("/infer"):
        meta_url = meta_url[: -len("/infer")]
    if "/v2/models/" not in meta_url:
        meta_url = f"{meta_url}/v2/models/{model_name}"
    hdrs = {k: v for k, v in headers.items() if k.lower() != "content-type"}
    r = requests.get(meta_url, headers=hdrs, timeout=timeout)
    r.raise_for_status()
    for inp in r.json().get("inputs") or []:
        shape = inp.get("shape") or []
        if len(shape) == 4 and shape[2] == shape[3]:
            return int(shape[2])
    return 640


def parse_expected_imgsz(error_text: str) -> Optional[int]:
    """Parse OVMS 'Expected: (1,3,H,W); Actual: ...' shape mismatch."""
    m = re.search(
        r"Expected:\s*\(\s*1\s*,\s*3\s*,\s*(\d+)\s*,\s*(\d+)\s*\)",
        error_text or "",
    )
    if not m:
        return None
    h, w = int(m.group(1)), int(m.group(2))
    return h if h == w else None


def infer_url(endpoint: str, model_name: str) -> str:
    url = endpoint.rstrip("/")
    if url.endswith("/infer"):
        return url
    return f"{url}/v2/models/{model_name}/infer"


def build_headers(
    host_header: Optional[str] = None,
    token: Optional[str] = None,
) -> dict[str, str]:
    headers = {"Content-Type": "application/json"}
    host = host_header if host_header is not None else os.environ.get("INFERENCE_HOST_HEADER")
    if host:
        headers["Host"] = host
    tok = token if token is not None else os.environ.get("INFERENCE_TOKEN")
    if tok:
        headers["Authorization"] = f"Bearer {tok}"
    return headers


def post_infer(
    endpoint: str,
    model_name: str,
    image_path: Path,
    imgsz: int,
    headers: Optional[dict[str, str]] = None,
    timeout: float = 120.0,
) -> tuple[int, dict[str, Any]]:
    """
    POST one image to KServe V2. Canary may split 320 and 640 on one URL, and
    each call picks a revision independently, so keep adapting to the Expected
    size until a request matches. Returns (imgsz_used, response_json).
    """
    headers = headers or build_headers()
    url = infer_url(endpoint, model_name)

    def _once(size: int) -> requests.Response:
        payload = {
            "inputs": [
                {
                    "name": "images",
                    "shape": [1, 3, size, size],
                    "datatype": "FP32",
                    "data": load_image_chw(image_path, size),
                }
            ]
        }
        return requests.post(url, headers=headers, json=payload, timeout=timeout)

    resp = _once(imgsz)
    for _attempt in range(5):
        if resp.status_code != 400:
            break
        expected = parse_expected_imgsz(resp.text)
        if expected is None or expected == imgsz:
            break
        imgsz = expected
        resp = _once(imgsz)
    resp.raise_for_status()
    return imgsz, resp.json()


def output_tensor(response_json: dict[str, Any]) -> np.ndarray:
    """Extract first output tensor as numpy array from a V2 infer response."""
    outputs = response_json.get("outputs") or []
    if not outputs:
        raise ValueError("infer response has no outputs")
    out = outputs[0]
    data = out.get("data")
    shape = out.get("shape")
    if data is None:
        raise ValueError("infer output missing data")
    arr = np.asarray(data, dtype=np.float32)
    if shape:
        arr = arr.reshape(shape)
    return arr
