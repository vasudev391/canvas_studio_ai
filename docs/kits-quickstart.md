# Design kits: try it on your own servers

How to run the "Intermediate" (design kits and the strict kit-chat workflow) on NJ's machines.
Background: [workflows.md § 3.7a](workflows.md#37a-design-kits-and-kit-chats-the-intermediate).
Nothing here calls an outside service: the only model is your self-hosted Qwen.

## 1. Get the code

```bash
cd canvas_studio_ai
git fetch origin claude/project-thread-ojedvb
git checkout claude/project-thread-ojedvb
cd web
npm install            # no new packages: the same package-lock.json as main
```

## 2. Database

Nothing to do by hand. On start the app runs two new migrations, for PostgreSQL/PGlite and MySQL alike:
`0001_kits` (tables `kits`, `kit_versions`; new columns on `chats`, `messages`, `revisions`) and
`0002_kit_layers` (`chats.kit_layers`). Back up the database first if it holds data you care about.

## 3. Start it

```bash
npm run dev                     # or: npm run build && npm run start
```

Opening it from another computer on the LAN over plain http needs `COOKIE_SECURE=false` and
`ALLOWED_DEV_ORIGINS=<that host>` in `.env.local` (see [setup.md](setup.md)).

## 4. Point it at Qwen

Sign in as the admin → **Settings → AI model servers** → add your vLLM server
(`http://<host>:8000/v1`, model name as vLLM serves it) and make it active.
A context window of 32K tokens or more is recommended (`--max-model-len 32768`): the app reads it from
`/v1/models`, and refuses with a clear message when a kit and request don't fit, instead of cutting them.

## 5. Try the demo kit (5 minutes)

```bash
npm run sample:kit      # writes samples/kits/nj-demo-core.zip and nj-demo-eva.zip
```

1. **Design kits** (rail) → **Import a kit zip** → `nj-demo-core.zip`, then `nj-demo-eva.zip` (it builds on Core).
2. **Use for new chats** on *NJ Demo EVA*.
3. Home → describe a screen (or attach the SRS) → **Generate UI**. The chat shows the stage strip.
4. Answer the plan's questions → **Approve and plan screens** → check the screen plan and decide on any new widget → **Approve screen plan**.
5. **Screens** tab → **Build** each screen. Read the **Rules** list; **Approve this screen** only unlocks when every value is from the kit.
6. Download: the zip holds only approved screens, one HTML file per screen.

## 6. Make the real kits from the Flutter monorepo

**Design kits → Make a kit from code** → pick the monorepo's top folder. Only `.dart`, `pubspec.yaml`, fonts and
images in a `screenshots` folder are read. The model drafts one kit per package (shared, module, app) in the
background; check each package's role, untick any you don't want, and **Publish**. Kits start private; share them
from the kit page when they're right. Edit tokens and rules on the kit page: saving makes a new version, and chats
offer **Move to latest kit**, which re-checks every screen.

## 7. Run the tests

```bash
npm test                                   # 224 unit/API tests
npm run build && npm run e2e -- --trace off   # browser tests, incl. the kit flow with a fake model
```
