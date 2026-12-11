# Multi-stage: React SPA → FastAPI BFF with validation images.
# Build from repo root:
#   docker build -f viewer/Dockerfile -t aircraft-viewer .
# OpenShift:
#   oc start-build aircraft-viewer --from-dir=. --follow

FROM registry.access.redhat.com/ubi9/nodejs-22:latest AS frontend
USER 0
WORKDIR /opt/app-root/src
COPY viewer/frontend/package.json viewer/frontend/package-lock.json ./
RUN npm ci
COPY viewer/frontend/ ./
RUN npm run build

FROM registry.access.redhat.com/ubi9/python-312:latest
USER 0
WORKDIR /opt/app-root/src

COPY viewer/backend/requirements.txt ./requirements.txt
RUN pip install --no-cache-dir -r requirements.txt

COPY src/ ./src/
COPY viewer/backend/ ./viewer/backend/
COPY viewer/data/images/ ./viewer/data/images/
COPY images/data.yaml ./images/data.yaml
COPY --from=frontend /opt/app-root/src/dist ./viewer/frontend/dist

ENV PYTHONPATH=/opt/app-root/src \
    VIEWER_IMAGES_DIR=/opt/app-root/src/viewer/data/images \
    VIEWER_STATIC_DIR=/opt/app-root/src/viewer/frontend/dist \
    INFERENCE_ENDPOINT=http://aircraft-detector-predictor.object-detection-aircraft.svc.cluster.local \
    INFERENCE_SERVICE_NAME=aircraft-detector \
    HOME=/opt/app-root/src

# OpenShift arbitrary UID
RUN chgrp -R 0 /opt/app-root/src && chmod -R g=u /opt/app-root/src
USER 1001

EXPOSE 8080
CMD ["uvicorn", "viewer.backend.app:app", "--host", "0.0.0.0", "--port", "8080"]
