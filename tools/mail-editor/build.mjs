import { build } from "esbuild";
import { readFileSync as read, writeFileSync as write } from "node:fs";
import { createHash } from "node:crypto";

const bundle = await build({
  entryPoints: ["editor.js"],
  bundle: true,
  minify: true,
  write: false,
  target: "safari16",
  metafile: true,
});
const script = bundle.outputFiles[0].text;
const hash = createHash("sha256").update(script).digest("base64");
const css =
  [
    "prosemirror-view/style/prosemirror.css",
    "prosemirror-tables/style/tables.css",
  ]
    .map((path) => read("node_modules/" + path, "utf8"))
    .join("\n") + read("editor.css", "utf8");
const html = `<!doctype html><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'sha256-${hash}'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<style>${css}</style><body><header role="toolbar"></header><aside hidden></aside><main></main><script>${script}</script>`;
const packages = new Set(
  Object.keys(bundle.metafile.inputs)
    .filter((k) => k.startsWith("node_modules/"))
    .map((k) => k.split("/")[1]),
);
const dest = "../../OWAWidget/Resources/";
write(dest + "MailEditor.html", html);
write(
  dest + "MailEditor-Licenses.txt",
  [...packages]
    .sort()
    .map((p) => p + "\n" + read("node_modules/" + p + "/LICENSE", "utf8"))
    .join("\n"),
);
