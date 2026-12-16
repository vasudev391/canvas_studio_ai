# NJ Canvas AI Studio

An in-house tool, in the spirit of Google Stitch or Vercel v0, that turns a business requirements document (BRD/SRS) or a plain prompt into a styled HTML screen prototype.

The AI model runs on a self-hosted server. No outside AI services or cloud calls are used.

**How it works**

1. Sign in, start a chat, and paste or upload a BRD (PDF, Word, Excel, PowerPoint, text) or a screenshot.
2. The AI writes a plan. Review it and approve it.
3. The studio builds the screen as HTML and shows it in a live preview.
4. Ask for changes in the chat. Each change is a new revision you can view, compare and download.
5. Share a chat with colleagues, who can comment or make their own copy. Admins manage users, limits, models and prompts.

## The app: `web/` (Next.js)

Frontend and backend live in one Next.js project in [`web/`](web/).

- Next.js 16.5 (App Router, Node server), React 19, TypeScript, Tailwind CSS 4
- Backend logic in `web/server/` (plain TypeScript modules), HTTP API in `web/app/api/`
- PostgreSQL by default (embedded, no server needed for development), MySQL 8 as an option, through Drizzle ORM
- Sign-in with httpOnly cookies, roles (user, admin, super admin), per-user access to generated files

## Quick start

You need Node.js 22 LTS.

```bash
cd web
cp .env.example .env.local   # set JWT_SECRET and the default passwords
npm install
npm run dev                  # http://localhost:3000
```

On first start the app creates its tables and the default admin and user from `.env.local`.

## Documentation

Start with [`docs/README.md`](docs/README.md).

| Document | What's in it |
|---|---|
| [Setup](docs/setup.md) | Requirements, first run, every setting, Postgres or MySQL, Docker, common problems |
| [Architecture](docs/architecture.md) | Technology, folder layout, frontend, backend modules, security, every API route, all database tables |
| [Workflows](docs/workflows.md) | Each flow end to end (sign-in, plan, build, share, admin) with the functions and SQL it runs |
| [Delivery](docs/delivery.md) | Analysis, decisions, phase plan, build, deployment and maintenance |

## Other folders

These are earlier versions, kept for reference. The Next.js app replaces them.

| Folder | What |
|---|---|
| `flutter_app/` | Flutter version of the studio |
| `backend/` | FastAPI (Python) server used by the Flutter app |
| `app/` | First React + Vite version |
| `frontend/` | First single-file HTML version |

Their old docs are in [`docs/archive/`](docs/archive/).
