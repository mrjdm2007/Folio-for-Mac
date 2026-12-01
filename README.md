# Folio for Mac (v0.3)

A native SwiftUI app that uses the same notebook format as the Android app. Needs macOS 14 (Sonoma) or newer and Xcode 15 or newer.

## Run it
1. Unzip, then double-click `Package.swift`. Xcode opens the project.
2. Choose the **Folio** scheme and **My Mac** at the top, then press **Run** (⌘R).
3. If Xcode shows errors, send them to me. This code was written without a Swift compiler, so a few small fixes are likely.

To get a normal double-clickable app: in Xcode choose File > New > Project > macOS > App (SwiftUI), name it Folio, delete its template files, drag the `Sources/Folio` files in, then Product > Archive.

## Writing tips
- **Enter** starts the next paragraph. In a list it carries the list on; Enter on an empty list item ends the list.
- **Backspace** on an empty paragraph turns it back to plain text, then removes it.
- Start a line with `# ` for a title, `## ` for a heading, `- ` for a bullet, `1. ` for a numbered item, `[] ` for a checklist item, `> ` for a quote.
- Pasting several paragraphs creates one block per line.
- **Select many paragraphs:** drag down the left margin (the circles). Shift extends the selection, ⌘ adds to it, Esc clears it.
  A bar appears where you can turn all of them into Title, Heading, Bullets, Numbers and so on in one click.
- The **Blocks** menu has the same actions with shortcuts (⌥⌘1 Title, ⌥⌘2 Heading, ⌥⌘3 Bullets, ⌥⌘4 Numbers, ⌥⌘5 Checklist, ⌥⌘0 Plain text, ⇧⌘A select all).

## App icon
The icon shows in the Dock when you run from Xcode. For a normal `.app`, create a macOS App project in Xcode and drop `Branding/AppIcon.appiconset`
into its Assets, or set `Branding/AppIcon.icns` as the app icon.

## Sync
See `SUPABASE_SETUP.md`. Supabase is only a temporary mailbox; nothing is kept there. Then use Sync in the sidebar.

## Move notes with a backup file (works without sync)
- Android to Mac: on the phone, More > Backup > Export backup (JSON), send the file to the Mac (AirDrop, iCloud Drive), then in Folio choose File > Import Backup… (⇧⌘I).
- Mac to Android: File > Export Backup… (⇧⌘E), send it to the phone, then More > Backup > Import / restore backup.
Importing replaces everything on the receiving side, so import the newest copy.

## Where things are stored
Notes: `~/Library/Application Support/Folio/folio.json`, attachments next to it in `attachments/`.
The Folio AI key is stored in the macOS Keychain, not in the notes or backups.

## What is in it
Library tree with courses, chapters, topics; block editor (text, headings, lists, checklists, quotes, code, equations, tables, questions, fill-in-the-blank, flashcards, images, files); reading mode; search; tags; bookmarks and folders; trash; revision history; page export to PDF and Markdown; PDF viewer with highlights, notes, search and OCR (Vision); Word, PowerPoint and Excel files shown exactly as they look (Quick Look); flashcards with spaced repetition; question bank and practice; exams and syllabus; focus timer; task planner; converter, graph plotter, calculator, electronics tools, formula library; Folio AI.

## Not in this version
Sketch pad, PDF underline, resistor colour code, reminders and notifications.
