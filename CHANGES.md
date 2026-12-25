# What changed

Newest first. Shown on the download page after the password is entered.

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
