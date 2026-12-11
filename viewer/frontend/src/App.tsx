import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type PointerEvent as ReactPointerEvent,
} from 'react'
import './App.css'

export type Detection = {
  x: number
  y: number
  w: number
  h: number
  score: number
  classId: number
  label: string
}

export type UserBox = {
  x: number
  y: number
  w: number
  h: number
}

type AdvanceResponse = {
  id: string
  imageUrl: string
  imgsz: number
  detections: Detection[]
  vote?: string | null
}

type Status = 'loading' | 'ready' | 'error'

const MIN_BOX = 0.01

function normBox(x0: number, y0: number, x1: number, y1: number): UserBox | null {
  const x = Math.min(x0, x1)
  const y = Math.min(y0, y1)
  const w = Math.abs(x1 - x0)
  const h = Math.abs(y1 - y0)
  if (w < MIN_BOX || h < MIN_BOX) return null
  return {
    x: Math.max(0, Math.min(1, x)),
    y: Math.max(0, Math.min(1, y)),
    w: Math.max(0, Math.min(1 - Math.max(0, Math.min(1, x)), w)),
    h: Math.max(0, Math.min(1 - Math.max(0, Math.min(1, y)), h)),
  }
}

async function advance(
  vote?: 'green' | 'red',
  box?: UserBox | null,
): Promise<AdvanceResponse> {
  const body: { vote?: string; box?: UserBox } = {}
  if (vote) body.vote = vote
  if (box) body.box = box
  const res = await fetch('/api/advance', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  })
  if (!res.ok) {
    const detail = await res.text()
    throw new Error(detail || `advance failed (${res.status})`)
  }
  return res.json()
}

export default function App() {
  const [frame, setFrame] = useState<AdvanceResponse | null>(null)
  const [status, setStatus] = useState<Status>('loading')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [userBox, setUserBox] = useState<UserBox | null>(null)
  const [draft, setDraft] = useState<UserBox | null>(null)

  const frameRef = useRef<HTMLDivElement | null>(null)
  const dragOrigin = useRef<{ x: number; y: number } | null>(null)

  const pointerNorm = useCallback((clientX: number, clientY: number) => {
    const el = frameRef.current
    if (!el) return { x: 0, y: 0 }
    const r = el.getBoundingClientRect()
    const x = r.width > 0 ? (clientX - r.left) / r.width : 0
    const y = r.height > 0 ? (clientY - r.top) / r.height : 0
    return {
      x: Math.max(0, Math.min(1, x)),
      y: Math.max(0, Math.min(1, y)),
    }
  }, [])

  const runAdvance = useCallback(
    async (vote?: 'green' | 'red', box?: UserBox | null) => {
      setBusy(true)
      setStatus('loading')
      setError(null)
      try {
        const next = await advance(vote, box)
        setUserBox(null)
        setDraft(null)
        dragOrigin.current = null
        setFrame(next)
        setStatus('ready')
      } catch (err) {
        setError(err instanceof Error ? err.message : String(err))
        setStatus('error')
      } finally {
        setBusy(false)
      }
    },
    [],
  )

  useEffect(() => {
    void runAdvance()
  }, [runAdvance])

  const onPointerDown = (e: ReactPointerEvent<SVGSVGElement>) => {
    if (busy || status !== 'ready') return
    e.currentTarget.setPointerCapture(e.pointerId)
    const p = pointerNorm(e.clientX, e.clientY)
    dragOrigin.current = p
    setDraft({ x: p.x, y: p.y, w: 0, h: 0 })
  }

  const onPointerMove = (e: ReactPointerEvent<SVGSVGElement>) => {
    if (!dragOrigin.current) return
    const p = pointerNorm(e.clientX, e.clientY)
    const o = dragOrigin.current
    const box = normBox(o.x, o.y, p.x, p.y)
    setDraft(
      box ?? {
        x: Math.min(o.x, p.x),
        y: Math.min(o.y, p.y),
        w: Math.abs(p.x - o.x),
        h: Math.abs(p.y - o.y),
      },
    )
  }

  const onPointerUp = (e: ReactPointerEvent<SVGSVGElement>) => {
    if (!dragOrigin.current) return
    const p = pointerNorm(e.clientX, e.clientY)
    const o = dragOrigin.current
    dragOrigin.current = null
    const box = normBox(o.x, o.y, p.x, p.y)
    setDraft(null)
    if (box) setUserBox(box)
    try {
      e.currentTarget.releasePointerCapture(e.pointerId)
    } catch {
      /* already released */
    }
  }

  const detections = frame?.detections ?? []
  const drawBox = draft ?? userBox
  const canDraw = status === 'ready' && !busy

  return (
    <div className="shell">
      <header className="top">
        <div>
          <p className="brand">Aircraft detector</p>
          <p className="sub">Live KServe inference · presenter view</p>
        </div>
        <p className={`status status-${status}`} aria-live="polite">
          {status === 'loading' && 'Inferring…'}
          {status === 'ready' &&
            (detections.length
              ? `${detections.length} detection${detections.length === 1 ? '' : 's'}`
              : 'No detections')}
          {status === 'error' && 'Inference error'}
        </p>
      </header>

      <main className="stage">
        {frame ? (
          <div
            ref={frameRef}
            className={`frame${status === 'loading' ? ' frame-loading' : ''}`}
          >
            <img
              key={frame.id}
              src={frame.imageUrl}
              alt={`Aircraft ${frame.id}`}
              className="aircraft"
              draggable={false}
            />
            {status === 'ready' && (
              <svg
                className={`overlay${canDraw ? ' overlay-draw' : ''}`}
                viewBox="0 0 1 1"
                preserveAspectRatio="none"
                onPointerDown={onPointerDown}
                onPointerMove={onPointerMove}
                onPointerUp={onPointerUp}
                onPointerCancel={onPointerUp}
              >
                {detections.map((d, i) => (
                  <g key={`${frame.id}-${i}`}>
                    <rect
                      x={d.x}
                      y={d.y}
                      width={d.w}
                      height={d.h}
                      className="box"
                    />
                    <text x={d.x} y={Math.max(0.03, d.y - 0.012)} className="tag">
                      {d.label} {(d.score * 100).toFixed(0)}%
                    </text>
                  </g>
                ))}
                {drawBox && drawBox.w > 0 && drawBox.h > 0 && (
                  <rect
                    x={drawBox.x}
                    y={drawBox.y}
                    width={drawBox.w}
                    height={drawBox.h}
                    className="box-user"
                  />
                )}
              </svg>
            )}
            {status === 'loading' && (
              <div className="frame-veil" aria-hidden>
                <div className="spinner" />
              </div>
            )}
          </div>
        ) : (
          <div className="placeholder">
            <div className="spinner" aria-hidden />
            <p>Running inference before display…</p>
          </div>
        )}
        {error && <p className="error">{error}</p>}
      </main>

      <footer className="controls">
        <button
          type="button"
          className="btn btn-red"
          disabled={busy}
          onClick={() => void runAdvance('red')}
        >
          Reject
        </button>
        <button
          type="button"
          className="btn btn-submit"
          disabled={busy || !userBox}
          onClick={() => void runAdvance(undefined, userBox)}
        >
          Submit
        </button>
        <button
          type="button"
          className="btn btn-green"
          disabled={busy}
          onClick={() => void runAdvance('green')}
        >
          Accept
        </button>
      </footer>
    </div>
  )
}
