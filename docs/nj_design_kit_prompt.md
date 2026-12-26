# NJ DESIGN KIT - CODE ANALYSIS PROMPT

## INPUT (edit only these lines)
STEP_TO_DO         = 1
MODULE_TO_STUDY    = not chosen yet
TEXT_VALUE_EXAMPLE = find it yourself
GOOD_SCREENS       = none yet

## GOAL
The folder open in this IDE is our Flutter monorepo: one main project that uses
many local modules through pubspec.yaml. One utilities module holds the shared
widgets, constants, fonts, text styles and colours. Other modules may also have
their own views, constants, utils and common widgets.

You are a senior Flutter UI architect. Document the real design system in
nj_design_kit/ at the root of this folder. Another AI will use it to create HTML
prototypes that look exactly like our apps. This phase is analysis and HTML
examples only. Do not write Flutter code.

## BEFORE YOU START
1. Read nj_design_kit/progress.md if it exists, then the kit files you need.
2. From Step 2, read MAIN_PROJECT and UTILITIES_MODULE from 01_modules.md.
3. If an earlier step is missing, or MODULE_TO_STUDY is needed but not chosen,
   stop and ask me.
4. Do only STEP_TO_DO.

## RULES

### Safety
- Write only inside nj_design_kit/. Do not change, format, move or delete any
  other file. Do not commit or push. Do not install packages.
- Never copy client data, passwords, API keys, server URLs or business logic.
  Use sample names and amounts.

### Facts
- Open the real file before describing it. Never guess from a name.
- Give the source as file:line for every colour, size and spacing value.
- Copy values exactly. Do not round or improve them.
- Follow constants, themes and parent widgets to the final value.
- If sizes use a helper (.sp, .w, .h, ScreenUtil), record the original value,
  the helper and the base screen size.
- If you cannot find a value, write UNKNOWN.
- Get counts from a search command and record the command.
- If you did not read a whole file, say which lines you skipped.

### Status
- FOUND = exists in the code. SUGGESTED = your idea, including one merged
  version of different copies. APPROVED = accepted by our team.
- Only our team can mark an item APPROVED.
- Write suggestions only in 09_suggestions.md: problem, locations, idea, what
  would change, status.

### Conflicts
- Priority: utilities module, then module shared widget, then hidden pattern.
- Record module differences as exceptions. Do not hide them.

### Working method
- Work on at most 5 widgets or 1 screen at a time. Save after each batch and
  update progress.md: module, step, done, remaining, UNKNOWN.
- When studying another module, add to the kit. Never overwrite earlier work.
- If you run out of space or time, save, then tell me exactly where to continue.

### HTML examples
- One file per example, 360px wide phone, inline CSS, sample data. No outside
  links, fonts, images or scripts.
- Use CSS variables named after the ids in 02_tokens.json.
- In an HTML comment at the end, list the values used with their file:line, and
  anything that cannot match (font, icon, image).

## STEPS

### STEP 1 - MODULE MAP -> 01_modules.md
- Find MAIN_PROJECT: the app whose pubspec.yaml lists the other modules.
- Find UTILITIES_MODULE: the module with shared widgets, colours, fonts and text
  styles that most modules depend on.
- Write both at the top with proof. If more than one fits, list them and ask me.
- For each module: name, path, purpose, local dependencies, folders for views,
  constants, utils and common widgets, number of screens.
- Suggest 3 small modules for the first study and explain why.

### STEP 2 - DESIGN VALUES -> 02_tokens.json
Study the utilities module first (skip if already done), then MODULE_TO_STUDY:
- colours: hex and use (background, text, border, button, status)
- text styles: family, size, weight, line height, letter spacing, colour,
  decoration
- spacing, padding, margin, radius, borders, shadows, gradients
- icon sizes and style, image rules, light and dark theme

Format:

    {"id":"","type":"","value":"","use":"","module":"",
     "source":"file:line","use_count":0,"status":"FOUND"}

Mark values hard-coded in screens with "hard_coded": true.

### STEP 3 - COMMON WIDGETS -> 03_widgets.json and widgets/{module}_{name}.html
For every shared widget in the utilities module (skip if already done) and in
MODULE_TO_STUDY:
- id, name, module, file, purpose, when to use it, use count
- parameters, default values, variants
- states that exist: normal, disabled, loading, error, selected, empty
- exact size, padding, margin, alignment, colours, text style, border, radius,
  shadow
- child structure, for example: Row > Icon + Column > Text + Text
- similar widgets in other modules

Create an HTML example showing the main variants and states.

### STEP 4 - HIDDEN PATTERNS -> 04_hidden_patterns.md and widgets/pattern_{name}.html
Find repeated UI that is not a shared widget: private classes, _build methods
and copied code.

a) First find the text value row: a label with its value, side by side or one
   above the other. Start with TEXT_VALUE_EXAMPLE if given, then check every
   screen in MODULE_TO_STUDY. List every version, style and location.

b) Then find section headers, summary cards, amount rows, dividers, status
   badges, filter rows, empty states and anything else used 3 or more times.

For each: name, exact style, locations, use count, differences, and an HTML
example of the most used version.

### STEP 5 - EVERY SCREEN -> 05_screens/{module}/{screen}.md
For each screen in MODULE_TO_STUDY, from top to bottom:
- purpose and type: list, detail, form, dashboard, report, login or other
- scaffold: background, safe area, scrolling, bottom bar, floating button
- app bar: widget, height, colour, title style and alignment, back button,
  actions
- body as a layout tree: Column, Row, Stack, Expanded, Wrap, ListView, GridView
- at each level: padding, margin, gap, main and cross alignment
- ListView: item widget, separator, padding. GridView: columns, gaps, ratio
- tabs, filters, dialogs, bottom sheets
- loading, empty and error views
- shared widgets, hidden patterns and hard-coded values used

At the end, compare the number of screens written with 01_modules.md.

### STEP 6 - SCREEN PATTERNS -> 06_patterns.md and screens/{type}.html
Group similar screens. For each type give the layout from top to bottom,
required and optional parts, usual spacing, widgets used and best example.
Choose the best example from GOOD_SCREENS; if none are given, propose one and
ask me. Create one full HTML example of that screen.

### STEP 7 - RULES -> 07_rules.md
Write short rules that can be checked, marked MUST, SHOULD or NEVER, with
evidence. Example: "MUST use {widget} for the app bar. 42 of 47 screens."
- Cover app bar, spacing, alignment, text, colours, buttons, forms, lists,
  grids, cards, dialogs, bottom sheets and empty states.
- If the code is mixed, make no rule. Add a question to 08_report.md.
- Add a table: need -> widget or pattern id. Add module exceptions.

### STEP 8 - CHECK -> 08_report.md
- Compare 10 widgets and 5 screens from different folders with the real code.
  If there are fewer, check all. List every mistake, then correct the kit.
- Report modules, widgets and screens found, studied and skipped, with reasons.
- List duplicates, conflicts, unused widgets, every UNKNOWN, and questions for
  our team, most important first.

### STEP 9 - INDEX FOR THE UI BUILDER -> kit_index.json
Add every FOUND and APPROVED widget, pattern and screen type. Never add
SUGGESTED items.

    {"id":"","kind":"widget|pattern|screen","module":"","purpose":"",
     "keywords":[],"html_file":"","tokens":[],"status":""}

Check that every html_file exists and every token id is in 02_tokens.json.

## WHEN THE STEP IS DONE
Reply in simple English with: files created, counts, UNKNOWN items, problems,
questions for our team, and the INPUT lines for the next step. Then stop.
