# NJ Canvas AI Studio: developer documentation

NJ Canvas AI Studio turns a written request, a requirements document or a screenshot into a clickable HTML prototype,
using NJ's self-hosted model. Designers plan, build and revise screens in a chat, follow a reference Flutter project's
design system, share chats for comments, and admins manage accounts, usage limits and models.

The whole app, pages and API, is one Next.js project in [`web/`](../web). These documents describe the `nextjs` branch.

| Document | Read it to… |
|---|---|
| [1. Setup and configuration](setup.md) | Install, configure every setting, choose PostgreSQL or MySQL, run tests, fix common errors |
| [2. Architecture](architecture.md) | Understand the technology, folder layout, frontend, backend modules, security, every API route and every table |
| [3. System workflows](workflows.md) | Follow each action from click to database: sign-in, plan → approve → build, files, sharing, admin, jobs, with the SQL |
| [4. Delivery](delivery.md) | See the decisions and plan, build and release, deploy to production, back up, monitor and maintain |

```
 Browser ──▶ Next.js pages (app/(studio)) ──fetch /api──▶ route handlers (app/api) ──▶ server/<module>
                                                                                        ├─▶ PostgreSQL / MySQL (Drizzle)
                                                                                        ├─▶ STORAGE_DIR (HTML files, uploads)
                                                                                        └─▶ model server (OpenAI-compatible)
```

Quick start:

```bash
cd web && npm install && cp .env.example .env.local   # set JWT_SECRET and the default passwords
npm run dev                                           # http://localhost:3000
```

Older documents for the Flutter app and FastAPI backend are kept in [`archive/`](archive/) for history only. Don't
follow them for the current system. Design specs from earlier work are in [`superpowers/specs/`](superpowers/specs/).
