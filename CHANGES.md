# What changed

Newest first. Shown on the download page after the password is entered.

## 2 January 2027, Flutter code of a screen

- **The Code tab has a language choice: HTML or Flutter.** HTML shows the screen's code as before. **Flutter** offers **Make Flutter code**: the AI writes one Dart file with the same texts, colours and layout as the screen on the canvas, with a `main()` so the file runs on its own. Copy it, or download it as a `.dart` file.
- **The screen itself stays HTML.** The preview, tap to change, versions, the requirement check and the PDF work as before; run the Dart file in your Flutter project to see it. Each revision gets its own Flutter code, and the refresh button makes it again.
- The choice of language is kept in the browser, and is also under **Settings → Generation**. The Flutter code of the newest screens is kept in the browser too, so it isn't asked for again after a refresh. **Download** on the canvas offers the `.dart` file once it is made.
- Asked in the chat for Flutter code, the AI now says where to find it instead of only saying that it makes HTML.
- Builds now come from the branch `flutter-studio-web-v3`. The download page and the web app are the same as before.
- The database has not changed, so the version before this one still opens it.

## 2 January 2027, the web app asks for the first account

- **A new browser now opens on Welcome to NJ Canvas AI**, with one button: **Create the admin account**. There is no preset password: choose your own, and you are signed in as the admin straight away. Until now the page showed only the sign-in form, with the way to create an account at the bottom.
- Only the web app on the download site works this way. The download and its server are unchanged.

## 2 January 2027, the web app online

- **NJ Canvas AI now also runs straight from the download site**, with no install: open **Try it in the browser** at the top of the download page, or add `app/` to its address, and enter the same password. Each build puts its own web app there.
- **It keeps everything in the browser**: accounts, chats, projects and model settings. There is no server behind it, so nothing is shared between browsers or people. The first account made in a browser is its admin.
- **To make screens, add a model under Admin, AI models.** A model on the same computer works, for example Ollama at `http://localhost:11434` when it is started with `OLLAMA_ORIGINS` set to the site's address. A model at another computer's `http://` address can't be reached from the `https://` site.
- The browser keeps the unlocked app, so it opens at once next time; `app/?lock` removes it. The download, the backend and the database are unchanged.

## 2 January 2027, the download page in NJ Theme

- **The download page now has the NJ Theme look**: white, with the blue of njgroup.in for headings and buttons, its light grey band behind "How to start it", and the NJ logo red for the lock and the line at the top. Solid colours only.
- **Every change note shows again.** Notes written right under a date, without a group title, were left off the page; bold words now show as bold.
- The app itself is unchanged, and so is its database.

## 2 January 2027, NJ Theme

- **A new choice under Settings > Appearance: NJ Theme.** It uses the three colours of njgroup.in: the blue of its headings for buttons and selections, the red of the NJ logo for marks, and white with the site's light grey behind the panels. Solid colours only, no gradients.
- The choice is kept after a refresh, like Dark, Light and System.
- The database has not changed, so the version before this one still opens it.

## 1 January 2027, Gemini model list asked the way Google shows it

- **The Gemini models are now asked for exactly as in Google's own example**: the list of models with only the key, and nothing else. Before, an extra page size was sent along. Gemini on Google Cloud is unchanged.
- The database has not changed, so the version before this one still opens it.

## 1 January 2027, Gemini by key, with a model dropdown

- **No model is named before there is a key.** Until now the form already said gemini-4-carbon, which a free Google key can't use, so every test and every screen failed.
- **The models of the key are in a dropdown.** Enter the key, wait a moment, open the list or type to search it, and choose one. **Add another model** saves several with the same key. A name that isn't in the list can still be typed.
- **Models that Google has closed for new users are left out** of the Gemini list.
- **When a model can't be used, the reason is shown**: the plan of the key doesn't include it, or its limit is reached and when to try again.
- **Office networks with their own certificate work for the answers too**, not only for the list.
- **Pasting `GEMINI_API_KEY: ...` alone is enough**; the models then load. The same for the key names of Claude and OpenAI.
- **Google sign-in says why there is no project** to choose, with a button to look again.
- A connection test asks once instead of three times, so it doesn't end in "took too long". A saved key is now said to be saved.
- The database has not changed, so the version before this one still opens it.

## 31 December 2026, only HTML, models by key, Google sign-in, where to find the values

- **Only HTML screens are made.** When a model answers with Flutter or other program code, it is asked once more for the same screen as HTML. If that fails too, a short message says so, without the code. The setting "HTML → Flutter code" is gone.
- **The models load by themselves** as soon as a key is entered: all models of the key that can make a screen, newest first, with a search box. This works for Gemini, Claude, OpenAI and company servers. If the suggested model isn't on the key, another one is chosen.
- **A refused key says why**, in the words of the service, and where to make a new one. Spaces around a copied key no longer matter. A Gemini model that doesn't know an option is asked without it. The certificates of the office network are trusted, as the computer does.
- **Sign in with Google.** In the Gemini form, an admin presses the button, finishes on Google's page on the computer that runs the Studio, and picks a project. It needs Google's tool gcloud there. The chosen project is now always named to Google, which refused many sign-ins without it.
- **Where to find the values:** a page in Settings → AI model, and a button in the form, say for every box what to enter and where to get it.
- "Outside the company" is no longer repeated in the chat and the list. The form says once who gets your files.
- **The sign-in boxes are empty after signing in**, and after changing between User login and Admin login. The browser no longer fills them in by itself.
- **Drag the preview to any size.** Pull the right edge, the bottom edge or the corner of the device. Mobile, Tablet and Desktop each keep their own size until a refresh. A double-click on the edge brings the normal size back. The full screen and the PDF use the same size.
- **The menus on the left get small.** In the admin panel only the icons stay; beside a chat the chat list hides. The choice is kept in the browser.
- **You see when a chat is done.** Under the newest answer: Finished, Your turn, or It didn’t work, with what you can do next. In the chat list: a mark. On another page: a message with **Open**. In another tab or program: a notification of the browser, which asks once if it may. And a short sound. Settings → **When the AI is done** turns the last two off. Browser notifications need https or the app on this computer; at a plain http address on the office network the other signs still work.
- The database has not changed, so the version before this one still opens it.

## 31 December 2026, requirement check, tap to change, views, approval, PDF

- **Check requirements.** On the newest answer of a chat with a document, the AI compares the screens with your files and lists what is done, what is missing and which screens aren't made yet. **Add it** asks for a missing one, **Add all** for every one. "Done" needs words that are really on the screen, and a point that isn't in your files is left out. The AI can still be wrong. It doesn't count as a generation; long files are read in up to 12 parts.
- **Tap a part to change it.** Press the pointer button above the preview, tap a button or text, and write the change. Only that part is named to the AI. Esc stops it.
- **Empty, error and loading views.** The View menu above the preview asks the AI to make them, and then switches between them.
- **Approve a version.** You, or a colleague who can comment, press **Approve REV B**. Everyone with the chat sees who approved which version and when. A new version has to be approved again. It is kept in the audit log.
- **PDF of all screens.** Download → All screens · PDF opens the browser's print window, with each screen on a page of its own. Choose "Save as PDF" there.
- The buttons above the preview use a second row when the window is narrow, so none is hidden.
- The database has not changed, so the version before this one still opens it.

## 30 December 2026, Gemini, Claude and OpenAI

- **Gemini, Claude and OpenAI (Codex) can be used**, beside the models on the company network. They are off until a super admin turns on **Allow Gemini, Claude and OpenAI** in Admin → Settings, which is written to the audit log. Turning it off stops them at once, also the ones already added.
- **Gemini can be connected in three ways** (Connect with, in its form): an **API key** from Google AI Studio; the **service account file** of Google Cloud, for companies that buy Gemini there, with the region you choose; or **this computer's sign-in** (`gcloud auth application-default login` on the PC that runs the server), which only an admin can use. The file is stored encrypted and never shown again.
- **Several models at once.** Tap the ones you want in the list after Test connection, or type their names with commas between them: they are saved with the same key. Settings pasted as JSON or YAML with several models have **Add all**.
- **In the settings file too:** `LLM_PROVIDER=gemini` (or claude, openAiCloud) with LLM_MODEL and LLM_API_KEY, without an address. A super admin must still allow it, and somebody must choose it.
- **Only a key is needed.** Choose the service in Settings → AI model → Add provider, or paste JSON or YAML such as `provider: gemini`. The address is fixed, so the key goes only to that service. An API key is needed; a chat subscription isn't enough.
- **As many models as you like**, for example two Qwens, two Geminis and a Claude. Everyone picks theirs from the menu in the chat, also in the middle of one; until then they get the one an admin chose. Models outside the company are marked, and none is used until someone chooses it.
- **What leaves the company:** prompts, files and pictures sent to these models. E-mails, mobile, PAN and Aadhaar numbers in the text are hidden first; names, and anything in a picture, are not.
- The first start after this update installs one new Python package, so that PC needs the internet once.

## 30 December 2026, design kit, design check, office access, daily backup

- **Design kit.** Add the folder or .zip made with docs/nj_design_kit_prompt.md under Projects, alone or inside a Flutter project. A kit that isn't finished works with what is there. Each screen gets the rules, the exact values and only the widget, pattern and screen examples it needs, so it also fits small models. The project page shows what the kit holds and which parts have no example. The kit's rules and HTML examples are saved on the Studio server.
- **Design check.** After a build that follows a project, the chat lists colours and fonts that are not in its design, and with a design kit also text sizes, spacing and corners. **Use the design's values** replaces those that have a close match, as a new version; Undo brings the old one back. The old line "Checked output with the validator" is gone, because nothing was checked.
- **Colleagues can open the app** when you start it with `bash serve-web.sh --office`. It prints the address to give them. Without it, only this PC can open the app, as before. The connection is not encrypted, so use it only on the office network.
- **Daily backup.** The database is copied once a day to studio-data/backups and the last 7 days stay. `python3 backend/restore_backup.py` puts one back. Uploaded files and PostgreSQL are not included.
- **Test your AI model** with `python3 backend/quality_test.py`. It tries the same five example documents each time and writes a report that is compared with the last run. Your own .txt and .md files work too.

## 30 December 2026, several files, one screen at a time, and chat basics

- **Several SRS files at once.** The plan says what each file asks for, lists all screens with the file each one comes from, and asks once: "Shall I make the UI for all 6 screens?"
- **Screens are built one by one** and joined into one prototype. Each finished screen shows at once, the list says which one is being made, and it counts as one use of the daily limit. If one screen fails, the finished ones stay and **Go on** makes the rest.
- **Stop** takes the place of Send while the AI works. What is finished stays.
- **Resend** is now under your own message when its answer failed or was stopped (it was Retry, under the error).
- **Edit** your last message and send it again. The new answer takes the place of the old one, and its files stay attached.
- **Copy** is under every message.
- **Files show at once with a round progress** while they are read. Send waits until all are ready.
- **A .zip with a Flutter project** can be attached, dropped or chosen under Add project. It becomes the reference project of that chat. A .zip without Flutter code is refused with a message.
- **After a refresh** the chat goes on showing the work, and the browser asks before you close the page while the AI works.
- **Jump to latest** in long chats, and light or dark theme is remembered in this browser.

## 30 December 2026, changes in the same chat, big screens, no timed sign-out

- **Changes in the same chat work again and again.** The AI now sends only the parts that change, and the rest of the page stays exactly as it is. It also gets the last messages, so "no, darker" makes sense.
- **Nothing is called done when it isn't.** If the page didn't change, the AI is asked once more. If it still didn't, the chat says so and no new version is saved. If one part of a change found no place, the answer says that too.
- **Big screens are finished.** When an answer is cut off, the AI goes on where it stopped, up to 8 times. It counts as one use of the daily limit. If a screen still can't be finished, the message names the right setting: Max output tokens.
- **All your files are used.** The app uses the model's whole context window instead of 60,000 letters. Several files share the room fairly, and the plan says when a file didn't fit.
- **A new SRS in a chat with a screen:** the plan compares it with the screen that is there and lists what is new and what changes. An HTML page you attach to a new chat is changed, not written again.
- Long answers in words are shown whole.
- **No sign-out after one hour.** You stay signed in while the tab is open, also after a refresh. Closing the tab or Log out signs you out. A sign-in nobody uses ends after 30 days.

## 29 December 2026, struck-through text

- **Struck-through text is left out** when Excel, Word, PowerPoint, LibreOffice and Markdown files are read: whole cells, words inside a cell, shapes, and text deleted with Track Changes. The AI no longer sees removed requirements.
- In screenshots, the AI is told to ignore what is crossed out. In a PDF the app can't tell which text is struck through, so use the Word or Excel file.

## 29 December 2026, Retry, drag and drop, paste, Log out

- **Retry** under an answer that failed: sends the same message, files and answers again. The new answer takes the place of the error, and files that were already read are not read again.
- **Drag and drop:** drop screenshots, Excel, Word, PDF or other files anywhere on the window, also on the prototype, in a new or existing chat. They wait in the chat box until you send.
- **Copy and paste:** press Ctrl+V to attach a screenshot, a copied picture or copied files. Copied text and Excel cells are still pasted as text.
- **Log out** is in the top bar of every page, and in the admin panel.
- After a refresh, typing "yes" on a plan also sends the answers picked before a failed build.

## 29 December 2026, accounts and on-premises models

- **Admin → Users → Add user:** an admin adds a person with a name, email and first password. Without a password, one is made and shown once. Only a super admin can add an admin.
- **Create an account** on the sign-in page: a new person fills in a form and an admin approves it. A super admin can turn this off, which also hides the button, or allow only some email domains, in Admin → Settings.
- Only on-premises AI models can be saved, tested or used, for admins too. The address must lead to this computer or the company network.

## 29 December 2026, full code review

### Safer
- A model added by a user is called only on a private network address. The server checks this before every call.
- The server also hides e-mail addresses, mobile, PAN and Aadhaar numbers in file text, including Aadhaar numbers written without spaces.
- One answer at a time in a chat, three requests at a time for each person, and 24 for everyone together.
- An update changes a copy of the database and uses it only when everything worked.
- Chat messages and uploads older than the time set in Admin → Settings are now really deleted, once a day.
- Without a server (local mode), each person's AI models are their own, and closing the tab signs out.

### Fixed
- Undo goes back one more screen each time you press it.
- A message you typed stays in the box when it can't be sent, and when you switch tabs in the chat panel.
- Answers picked on a plan stay picked after a failed build. If the AI asks something instead of building, the plan can be approved again.
- Deleting a shared style during a build no longer changes the chat's last message.
- If the server refuses to delete, rename or archive a chat, the chat comes back and you see why.
- A search that is still active is shown in its box in History and Admin → Users. Usage & limits always shows everyone.
- Buttons and side menu rows work with the Tab, Enter and Space keys.
- The reminder to change your password is shown again to the next person.
- Comments are marked as resolved only after a new screen is made from them.
- On a phone, the app goes to the preview only when there is a new screen.

## 29 December 2026, second update

### New
- Paste your AI model's settings as JSON or YAML in Settings → AI model → Add provider. The form fills in, and the connection is tested.
- The connection test now asks the model a one-word question, so it shows that the model really answers.

### Faster
- The chat list no longer downloads every screen. A chat's screens load when you open it.
- The app's files are sent compressed.
- Prototypes and Admin → Designs show 12 live screens at a time.
- With Ollama, the model stays loaded for 30 minutes after an answer.

### Safer updates
- Saved models, settings and chats stay when the app is updated. A server setting no longer replaces a change made in the app.
- The database is copied to studio-data/backups before an update changes its tables. The last 5 copies are kept.
- Starting the app after a code change replaces the old backend.

### Fixed
- Undo and Restore are saved, so the next change builds on the restored screen.
- If the server stops while it is building, the chat says so and the plan can be approved again.
- Admin → Users shows everyone, not only the first 100 people.
- Previews on Prototypes no longer cover the title and buttons.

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
- You stay signed in for one hour, also after refreshing the page. Then you are signed out and sign in again. Closing the tab signs you out too. (Changed on 29 December 2026: the one-hour limit is gone.)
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
