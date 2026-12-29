# What changed

Newest first. Shown on the download page after the password is entered.

## 29 December 2026

### New
- Add a project from Git: Projects → Add from Git. Enter the address, a branch if you need one, and an access token for a private repository. The token is used once and never saved.
- Remove a project from its own page.
- Connect a whole Flutter project as a reference: Projects → Choose folder. All its modules are read together. The code stays in your browser; only colours, sizes and widget names are saved.
- A project button beside the paperclip, in new and existing chats. The chat stays open, and the choice is kept after a page refresh.
- Refresh reads the project's folder again after your code changes.
- Plans list what the AI assumed, so you can correct it.

### Changed
- The AI asks 0 to 3 questions, and not about things you, your files or the project already answered.
- The sidebar always shows all your chats. Clicking a project there opens its design.
- You stay signed in for one hour, also after refreshing the page. Then you are signed out and sign in again. Closing the tab signs you out too.
- A new chat starts without a project. Choose one with the button beside the paperclip.
- Settings no longer has a default reference project.

### Fixed
- Long pages have a scrollbar you can pull, and a project with hundreds of screens keeps a short page.
- A project's colours, text sizes, spacing and widgets now reach the AI. Before, the project was saved empty.
- After signing out, the next person on the same tab no longer sees the previous person's chats.
- A short server outage no longer signs you out.

## 27 December 2026

### New
- Attach an SRS, BRD, Excel, Word, PDF or PowerPoint file and the AI explains it part by part in the chat, asks questions, and builds only after you say start.
- Excel files are read tab by tab. Wireframes drawn with shapes and pictures inside a tab are looked at as images.
- You can add your own AI model in Settings → AI model. Only you see it, and it must run on your own network.

### Changed
- E-mail addresses, mobile, PAN and Aadhaar numbers in files are hidden before the AI reads them.
- With Ollama, the context length set for the model is now used, so long answers are cut off less.

### Fixed
- A chat started while the chat list was still loading no longer disappears.

## 25 December 2026

### New
- New chat works like a conversation. Your messages and the answers appear above the chat box, and the design screen opens only after you say yes.
- Small talk gets a fitting answer, and the AI remembers the questions it asked you.
- The paperclip opens a menu: files, photos, documents, a screenshot to rebuild, or an SRS / BRD to read.

### Changed
- Smaller text on New chat, and an arrow button to send. Enter sends, Shift+Enter adds a line.

### Fixed
- If the AI runs out of room before it finishes a screen, the app says so and you can say yes again.

## 24 December 2026

### New
- The app checks your request first. "hello world" or an unclear message gets a reply, not a screen.
- For documents and screenshots, it tells you what it understood and asks questions. It builds only after you say yes.
- You can start another screen while one is still being made.
- All data is kept in one database, `studio-data/studio.db`. The development app and the web build share it.
- A script copies your data to PostgreSQL when you are ready for a server.
- Admin, Errors lists each problem once, with how often it happened and a report you can copy.
- `setup-qwen.sh` installs a small Qwen model for testing on a Linux PC.
- Every change is tested and built automatically.
- The download page keeps the last 5 builds, each with its version, date and details.

### Changed
- New chat is simpler: the chat box is at the bottom with empty space above it. The examples, recent chats and reference projects lists are gone from this page. Chats and projects stay in the sidebar.

### Fixed
- "Database is locked" while a screen was being made.
- The New chat page stayed stuck after an error.
- A reply to a plan could lose the first request and its files.
- The "Yes, build it" button was partly hidden.
- The usage numbers on the admin user page ran over the edge.
