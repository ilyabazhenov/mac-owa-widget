# Mail editor

The app loads the bundled editor offline. Building the Mac app does not require Node.
When changing the editor, run these commands from this directory and commit both
generated files under `OWAWidget/Resources` along with the sources.

```sh
npm ci
npm run build
npx playwright install webkit
npm test
```

Only the bundled script is allowed by the HTML content security policy.
The native bridge passes a validated fragment as an argument after load.
The editor returns an empty string for an unchanged document, null for a pending
link or input composition, and markup for edits. Swift validates edited markup
before review and submission. External images, scripts and arbitrary CSS are
not accepted. The email reader remains script-free.
