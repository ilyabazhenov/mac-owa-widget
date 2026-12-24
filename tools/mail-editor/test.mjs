import { webkit } from "playwright";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const pageSource = readFileSync(
  "../../OWAWidget/Resources/MailEditor.html",
  "utf8",
);
const browser = await webkit.launch();
try {
  const page = await browser.newPage({ viewport: { width: 720, height: 410 } });
  const errors = [];
  page.on("pageerror", (err) => errors.push(err.message));
  page.on("request", (r) => errors.push(r.url()));
  await page.setContent(pageSource);
  const source =
    '<p>Встреча в пятницу</p><p><a href="https://example.org/">План</a></p><table><tr><th>Тема</th><th>Кто</th></tr><tr><td>Сроки</td><td>Иван</td></tr></table><p>С уважением, <i>Олег</i></p>';
  await page.evaluate((html) => window.startEditor(html, true), source);
  const result = () => page.evaluate(() => window.editorResult());
  assert.equal(await result(), "");
  const editor = page.locator(".ProseMirror");
  assert.equal(await editor.locator("table").count(), 1);
  await editor
    .locator("p")
    .first()
    .dblclick({ position: { x: 12, y: 9 } });
  await page.getByTitle("Жирный").click();
  assert.match(await result(), /<strong>Встреча/);
  await page.getByTitle("Цвет", { exact: true }).selectOption("#164eaa");
  await page.getByTitle("Размер").selectOption("13pt");
  await page.getByTitle("Фон").selectOption("#fff2a8");
  await page.getByTitle("↔").selectOption("center");
  let html = await result();
  for (const needle of [
    'data-color="#164eaa"',
    'data-size="13pt"',
    'data-bg="#fff2a8"',
    'data-align="center"',
    "<em>Олег</em>",
    'href="https://example.org/"',
  ])
    assert.ok(html.includes(needle), html);
  assert.ok(!html.includes("style="), html);
  await editor.locator("td").last().dblclick();
  await page.keyboard.insertText("Анна");
  assert.ok((await result()).includes("Анна"));
  await page.getByTitle("Отменить", { exact: true }).click();
  assert.ok((await result()).includes("Иван"));
  await page.getByTitle("Повторить").click();
  await page.getByTitle("Таблица").selectOption("1");
  assert.equal(await editor.locator("tr").count(), 3);
  await page.getByTitle("Таблица").selectOption("2");
  assert.equal(await editor.locator("tr").first().locator("td, th").count(), 3);
  await editor.locator("a").click();
  await page.getByTitle("Ссылка").click();
  assert.equal(await result(), null);
  await page.locator("input").fill("https://example.org/new");
  await page.locator("input").press("Enter");
  assert.ok(
    (await result()).includes('<a href="https://example.org/new">План</a>'),
    await result(),
  );
  await editor.locator("p").first().click();
  await page.getByTitle("Список", { exact: true }).click();
  assert.match(await result(), /<ul>/);
  await page.getByTitle("Нумерация").click();
  assert.match(await result(), /<ol>/);
  assert.deepEqual(errors, []);
  if (process.env.EDITOR_SCREENSHOT)
    await page.screenshot({ path: process.env.EDITOR_SCREENSHOT });
  console.log(
    "WebKit passed: unchanged, formatting, table edits, links, history, lists, network isolation",
  );
} finally {
  await browser.close();
}
