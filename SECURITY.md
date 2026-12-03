# Security policy

## Reporting a vulnerability

Please report privately through GitHub: **Security › Report a vulnerability** on this repository
(private vulnerability reporting). Do not open a public issue for a security problem.

Include what you found, how to reproduce it, and the version (menu › About Super App). You will get
an answer within a week.

## What is in scope

Anything that lets clipboard history, selected text or shelf items leave the Mac they belong to,
reach the log, or be read by another user or process; anything that makes Super App post events,
move windows or change files without the user asking; and problems with the update check or the
release signing.

## Design notes

How data is stored and what leaves the Mac is described in the README under "Privacy and
security". Super App is not sandboxed, so it relies on macOS privacy permissions (Accessibility,
Screen Recording) and on its own discipline: see `AGENTS.md` for the rules contributors follow.
