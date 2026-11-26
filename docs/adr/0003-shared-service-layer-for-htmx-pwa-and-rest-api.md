---
status: accepted
---

# Shared Service Layer for Local-First HTMX PWA and JSON REST API

PocketLedger exposes both a Mobile-first PWA (FastAPI, Jinja2, HTMX, locally compiled Tailwind CSS, and vendored HTMX JS with zero external CDN dependencies) and a versioned JSON REST API (`/api/v1/...` with OpenAPI docs) on top of a single shared Python domain and service layer.

## Considered Options

- **Separate SPA frontend (React/Vue)**: Introduces a heavy JavaScript build pipeline and pulls focus away from Python backend engineering.
- **HTML-only HTMX routes without JSON API**: Weakens backend API design showcase value and makes future integrations (such as a Telegram Bot) harder to attach cleanly.

## Consequences

Both UI and API surfaces stay behaviorally consistent through one source of truth, and the PWA executes 100% offline locally once dependencies are installed.
