# Viewer SPA

Vite + React + TypeScript UI for the aircraft detection presenter.

- Proxies `/api` to the FastAPI BFF (`vite.config.ts` → `localhost:8080` in dev).
- Drag on the image to draw a user box; **Submit** stays disabled until a box exists.
- Production build is baked into the multi-stage image via [`../Dockerfile`](../Dockerfile).

See the parent [`viewer/README.md`](../README.md) for UX, API, and OpenShift deploy.
