# NJ Canvas AI — setup request for IT

Team: Vasudev Vyas (lead), Vrushti Bhatt, Abhishek Choksi · Internal AI hackathon, Track 01
Purpose: build and run an internal UI-generation tool that uses NJ's self-hosted Qwen model.
No cloud AI services are used. All software below is free / open-source.

## A. Developer laptops (3 machines)

| Software | Version | Why |
|---|---|---|
| Git | 2.40+ | Source code |
| Python | 3.12 (3.10 minimum) with `pip` and `venv` | Backend (FastAPI) |
| Flutter SDK (includes Dart) | stable 3.38+ | App for web, desktop, mobile |
| Google Chrome or Microsoft Edge | current | Run and test the web app |
| VS Code (+ Flutter, Dart, Python extensions) **or** Android Studio | current | Editor |
| DBeaver Community (optional) | current | Look at the database |
| Postman or Bruno (optional) | current | Test the API |

Only if we build the **Linux desktop** app: `clang cmake ninja-build pkg-config libgtk-3-dev`.
Only for **Windows desktop**: Visual Studio 2022 Build Tools with "Desktop development with C++".
Only for **Android**: Android Studio + Android SDK. (iOS/macOS builds need a Mac with Xcode — not
needed for the hackathon.)

## B. Backend server (1 VM, Linux, can be small)

| Item | Request |
|---|---|
| VM | Ubuntu 24.04 LTS, 2–4 vCPU, 8 GB RAM, 50 GB disk (uploads + database) |
| Python | 3.12 with `venv` |
| Database | PostgreSQL 16 (for the hackathon demo SQLite also works, no install needed) |
| Web server (optional) | nginx, to serve the built web app and pass `/api` to the backend |
| Port | 8000 (backend) reachable from the team's laptops on the internal network |
| Service | permission to run the backend as a `systemd` service |

The backend runs separately from the GPU server; it only calls the Qwen server over the network.

## C. Python packages (installed with pip inside a virtual environment)

`fastapi`, `uvicorn[standard]`, `sqlalchemy` 2.x, `alembic`, `psycopg[binary]` (PostgreSQL),
`pydantic-settings`, `argon2-cffi` (password hashing), `pyjwt`, `python-multipart` (uploads),
`openai` (OpenAI-compatible client for our Qwen server), `httpx`, `pypdf`, `python-docx`,
`openpyxl`, `python-pptx`, `python-dotenv`, `pytest`.

## D. Flutter packages (fetched by `flutter pub get`)

`flutter_riverpod`, `go_router`, `http`, `file_picker`, `shared_preferences`, `archive`,
`webview_flutter`, `url_launcher`, `web`, `flutter_lints`.

## E. Network access

| From → To | Why |
|---|---|
| Laptops + backend VM → `pypi.org`, `files.pythonhosted.org` (or NJ's internal mirror) | Python packages |
| Laptops → `pub.dev`, `storage.googleapis.com` (Flutter/Dart downloads) | Flutter SDK and packages |
| Laptops → `github.com` | Code repository |
| Backend VM → Qwen server (host + port, e.g. 8000) | Model calls |
| Laptops → Qwen server (during development only) | Testing the model directly |
| Laptops → backend VM port 8000 | Using the app |
| Backend VM → NJ SMTP relay | Account approval emails |

## F. Details we need from IT / seniors

1. Qwen server: address, port, model name, API key (if any), and whether it allows browser
   (CORS) requests from our app's address.
2. SMTP relay: host, port, sender address, login (if needed).
3. Which email domains are allowed to sign up.
4. An internal hostname and, if possible, an HTTPS certificate for the backend VM.
5. Any NJ standard for databases or single sign-on we should follow later.
