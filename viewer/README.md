# Aircraft detection viewer

Presenter GUI: FastAPI BFF + React SPA. The browser never calls KServe directly — the BFF loads validation JPEGs, posts V2 `/infer`, runs YOLO decode/NMS, and returns normalized boxes.

## UX

| Control | When to use |
|---------|-------------|
| **Accept** | Model looks right (true positive) or correctly empty (true negative) |
| **Reject** | Model boxes look wrong (false positive) |
| **Submit** | Model missed something — draw a teal box first (enabled only with a box), then advance (false negative) |

Model overlays are violet; the user-drawn box is teal. Votes / drawn boxes are accepted by the API for forward-compat but **not persisted** yet.

Samples are 32 images drawn from `images/valid/images` with `random.Random(42)` and copied under [`data/images/`](data/images/). See [`data/sample_manifest.json`](data/sample_manifest.json). They are not pre-labeled as true or false positives. Catalog order is shuffled (`CATALOG_SHUFFLE_SEED`, default `42`).

**Demo tip:** After notebook 00 (weak baseline) expect mostly empty overlays; after 04/05 promote a stronger model, Accept/Reject/Submit become meaningful on this set.

## Local run

```bash
# Terminal 1 — API (needs a reachable predictor)
export INFERENCE_ENDPOINT=http://aircraft-detector-predictor-….apps.…
pip install -r viewer/backend/requirements.txt
cd /path/to/repo && PYTHONPATH=. uvicorn viewer.backend.app:app --reload --port 8080
```

```bash
# Terminal 2 — SPA (Vite proxies /api → :8080)
cd viewer/frontend && npm install && npm run dev
```

Shared helpers: [`src/infer_client.py`](../src/infer_client.py), [`src/yolo_decode.py`](../src/yolo_decode.py).

## API

| Method | Path | Notes |
|--------|------|-------|
| `GET` | `/api/health` | Liveness + image count + endpoint |
| `POST` | `/api/advance` | Body optional `{ "vote": "green"\|"red", "box": {x,y,w,h} }`; returns next image + detections |
| `GET` | `/api/images/{id}` | Sample JPEG (path-traversal safe) |

## OpenShift

Requires namespace `object-detection-aircraft` and a Ready `aircraft-detector` InferenceService (notebook 00 or `ensure-baseline-isvc.sh`).

```bash
./openshift/discover-demo-env.sh --restart   # after ISVC Ready
./openshift/viewer/apply.sh                   # build + deploy + print Route
```

The Deployment overrides `INFERENCE_ENDPOINT` to the in-cluster predictor Service and optionally envFroms `aircraft-demo-env`. Namespace delete / `./openshift/teardown-demo.sh` removes viewer resources with the project.

## Env (BFF)

| Variable | Default | Purpose |
|----------|---------|---------|
| `INFERENCE_ENDPOINT` | in-cluster predictor URL | KServe V2 base |
| `INFERENCE_SERVICE_NAME` | `aircraft-detector` | Model name in `/v2/models/…/infer` |
| `DETECT_CONF` / `DETECT_IOU` | `0.25` / `0.45` | NMS thresholds |
| `VIEWER_IMAGES_DIR` / `VIEWER_STATIC_DIR` | baked paths in the image | Samples + SPA dist |
| `ADVANCE_SKIP_EMPTY` | `0` | If `1`, skip frames with zero boxes (avoid on weak baseline) |
| `CATALOG_SHUFFLE_SEED` | `42` | Stable shuffle of the image catalog |
