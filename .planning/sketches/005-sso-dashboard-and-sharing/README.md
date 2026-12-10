---
sketch: 005
name: sso-dashboard-and-sharing
question: "How should NJGroup SSO authentication, the Welcome Dashboard, Chat History management, Prototype Sharing permissions, and Profile/Settings fit the modern developer-tool aesthetic?"
winner: "A"
tags: [auth, sso, dashboard, sharing, prototypes, settings]
---

# Sketch 005: NJGroup SSO, Welcome Dashboard, Prototype Sharing & Settings

## Design Question
How should enterprise authentication (NJGroup-only SSO), the Welcome Dashboard, conversation management (rename/archive/delete/search), prototype sharing permissions, and user settings feel cohesive with the Variant A IDE workbench?

## Winner
**Variant A: Minimalist IDE Entry & Modal Share** — Selected for keeping SSO login, welcome launchpad, and prototype sharing lightweight and consistent with the Variant A 3-panel IDE shell.

## How to View
Open `.planning/sketches/005-sso-dashboard-and-sharing/index.html` in any browser.

## Variants
- **A: Minimalist IDE Entry & Modal Share ★ Selected** — Clean centered SSO card (validating `@njgroup.in` accounts only), focused Welcome launchpad, and compact modal Share & Export dialog inside the IDE shell.
- **B: Dedicated Portal Views** — Full-page portal tabs for Welcome Dashboard, Prototype Library (with inline access matrix & version list), and User Profile / Settings.
- **C: Command-Palette Launchpad + Inline Popovers** — Developer-first `Cmd+K` quick launcher for chats/projects, inline permission popover for sharing prototypes, and compact account/session drawer.
