import { Schema, DOMParser, DOMSerializer } from "prosemirror-model";
import { EditorState } from "prosemirror-state";
import { EditorView } from "prosemirror-view";
import {
  baseKeymap,
  toggleMark,
  setBlockType,
  wrapIn,
  lift,
  chainCommands,
} from "prosemirror-commands";
import { keymap } from "prosemirror-keymap";
import { history, undo, redo } from "prosemirror-history";
import {
  wrapInList,
  splitListItem,
  liftListItem,
  sinkListItem,
} from "prosemirror-schema-list";
import {
  tableNodes,
  tableEditing,
  addRowAfter,
  addColumnAfter,
  deleteRow,
  deleteColumn,
  deleteTable,
  goToNextCell,
} from "prosemirror-tables";

const tags = (...names) => names.map((tag) => ({ tag }));
const block = (name) => ({
  group: "block",
  content: "block+",
  parseDOM: tags(name),
  toDOM: () => [name, 0],
});
const inline = (name, ...aliases) => ({
  parseDOM: tags(name, ...aliases),
  toDOM: () => [name, 0],
});
const mark = (attr) => ({
  attrs: { value: {} },
  parseDOM: [
    {
      tag: "span[" + attr + "]",
      getAttrs: (el) => ({ value: el.getAttribute(attr) }),
    },
  ],
  toDOM: (m) => ["span", { [attr]: m.attrs.value }, 0],
});
const schema = new Schema({
  nodes: {
    doc: { content: "block+" },
    text: { group: "inline" },
    paragraph: {
      group: "block",
      content: "inline*",
      attrs: { tag: { default: "p" }, align: { default: null } },
      parseDOM: ["p", "div", "h1", "h2", "h3"].map((tag) => ({
        tag,
        getAttrs: (el) => ({ tag, align: el.getAttribute("data-align") }),
      })),
      toDOM: ({ attrs: a }) => [
        a.tag,
        a.align ? { "data-align": a.align } : {},
        0,
      ],
    },
    break: {
      inline: true,
      group: "inline",
      selectable: false,
      parseDOM: tags("br"),
      toDOM: () => ["br"],
    },
    quote: block("blockquote"),
    bullet: { ...block("ul"), content: "item+" },
    number: { ...block("ol"), content: "item+" },
    item: { ...block("li"), group: undefined, content: "paragraph block*" },
    ...tableNodes({ tableGroup: "block", cellContent: "block+" }),
  },
  marks: {
    bold: inline("strong", "b"),
    italic: inline("em", "i"),
    underline: inline("u"),
    strike: inline("s", "strike"),
    link: {
      attrs: { href: {} },
      inclusive: false,
      parseDOM: [
        {
          tag: "a[href]",
          getAttrs: (el) => ({ href: el.getAttribute("href") }),
        },
      ],
      toDOM: (m) => ["a", { href: m.attrs.href }, 0],
    },
    color: mark("data-color"),
    size: mark("data-size"),
    highlight: mark("data-bg"),
  },
});
const n = schema.nodes,
  m = schema.marks;
const toolbar = document.querySelector("header"),
  bar = document.querySelector("aside");
let view, initial;
function serialize() {
  const root = document.createElement("div");
  root.append(
    DOMSerializer.fromSchema(schema).serializeFragment(view.state.doc.content),
  );
  for (const el of root.querySelectorAll("*")) {
    if (el.hasAttribute("style")) el.removeAttribute("style");
    if (
      el.tagName === "P" &&
      el.attributes.length === 0 &&
      el.parentElement.matches("li,td,th") &&
      el.parentElement.childElementCount === 1
    )
      el.replaceWith(...el.childNodes);
  }
  return root.innerHTML.replaceAll("&nbsp;", " ");
}
function active(type) {
  const { selection: s, doc, storedMarks } = view.state;
  return s.empty
    ? type.isInSet(storedMarks || s.$from.marks())
    : doc.rangeHasMark(s.from, s.to, type);
}
function run(command) {
  view.focus();
  command(view.state, view.dispatch, view);
  refresh();
}
const controls = [];
function button(label, title, action, isActive, container = toolbar) {
  const b = document.createElement("button");
  b.type = "button";
  b.title = title;
  b.setAttribute("aria-label", title);
  b.textContent = label;
  b.onmousedown = (e) => e.preventDefault();
  b.onclick = () => {
    if (container === bar || bar.hidden) action();
  };
  container.append(b);
  if (isActive)
    controls.push(() => b.setAttribute("aria-pressed", String(!!isActive())));
  return b;
}
function menu(title, items, select) {
  const el = document.createElement("select");
  el.title = title;
  el.setAttribute("aria-label", title);
  el.add(new Option(title, ""));
  for (const [value, name] of items) el.add(new Option(name, value));
  el.onchange = () => {
    const v = el.value;
    el.selectedIndex = 0;
    if (v && bar.hidden) select(v);
  };
  toolbar.append(el);
}
function refresh() {
  for (const update of controls) update();
}
function list(type) {
  return (state, dispatch) => {
    const pos = state.selection.$from;
    for (let i = pos.depth; i > 0; i--) {
      const parent = pos.node(i);
      if (parent.type === type) return liftListItem(n.item)(state, dispatch);
      if (parent.type === n.bullet || parent.type === n.number) {
        dispatch(state.tr.setNodeMarkup(pos.before(i), type));
        return true;
      }
    }
    return wrapInList(type)(state, dispatch);
  };
}
function attribute(type, value) {
  const { state } = view,
    { from, to, empty } = state.selection;
  const tr = state.tr;
  if (empty) {
    tr.removeStoredMark(type);
    if (value !== "reset") tr.addStoredMark(type.create({ value }));
  } else {
    tr.removeMark(from, to, type);
    if (value !== "reset") tr.addMark(from, to, type.create({ value }));
  }
  view.dispatch(tr);
  view.focus();
}
function link() {
  bar.replaceChildren();
  bar.hidden = false;
  const field = document.createElement("input");
  field.type = "url";
  field.placeholder = "https://";
  field.required = true;
  field.pattern = "https?://.+";
  const { from, to, empty, $from } = view.state.selection;
  let start = from,
    end = to;
  const current =
    m.link.isInSet($from.marks()) ||
    m.link.isInSet($from.nodeAfter?.marks || []);
  if (empty && current) {
    const runs = [];
    $from.parent.forEach((node, offset) => {
      if (!current.isInSet(node.marks)) return;
      const begin = $from.start() + offset;
      if (runs.at(-1)?.end === begin) runs.at(-1).end += node.nodeSize;
      else runs.push({ start: begin, end: begin + node.nodeSize });
    });
    const run = runs.find((r) => r.start <= from && from <= r.end);
    if (run) {
      start = run.start;
      end = run.end;
    }
  }
  if (current) field.value = current.attrs.href;
  bar.append(field);
  view.setProps({ editable: () => false });
  const close = () => {
    bar.hidden = true;
    view.setProps({ editable: () => true });
    view.focus();
  };
  const apply = () => {
    if (!field.reportValidity()) return;
    const href = field.value;
    const tr = view.state.tr;
    if (start === end) {
      tr.insertText(href, start);
      end = start + href.length;
    }
    view.dispatch(tr.addMark(start, end, m.link.create({ href })));
    close();
  };
  button("✓", field.placeholder, apply, null, bar);
  button(
    "−",
    "−",
    () => {
      view.dispatch(view.state.tr.removeMark(start, end, m.link));
      close();
    },
    null,
    bar,
  );
  button("×", "×", close, null, bar);
  field.onkeydown = (e) => {
    if (e.key === "Enter") {
      e.preventDefault();
      apply();
    }
    if (e.key === "Escape") {
      e.preventDefault();
      close();
    }
  };
  field.focus();
}
function insertTable() {
  const cell = (type) => type.createAndFill();
  const row = (type) => n.table_row.create(null, [cell(type), cell(type)]);
  view.dispatch(
    view.state.tr.replaceSelectionWith(
      n.table.create(null, [row(n.table_header), row(n.table_cell)]),
    ),
  );
  view.focus();
}
window.startEditor = (html, russian) => {
  const t = (ru, en) => (russian ? ru : en);
  const root = document.createElement("div");
  root.innerHTML = html;
  initial = DOMParser.fromSchema(schema).parse(root);
  const bindings = {
    "Mod-b": toggleMark(m.bold),
    "Mod-i": toggleMark(m.italic),
    "Mod-u": toggleMark(m.underline),
    "Mod-k": () => {
      link();
      return true;
    },
    "Mod-z": undo,
    "Mod-Shift-z": redo,
    "Mod-y": redo,
    Enter: splitListItem(n.item),
    Tab: chainCommands(goToNextCell(1), sinkListItem(n.item)),
    "Shift-Tab": chainCommands(goToNextCell(-1), liftListItem(n.item)),
    "Shift-Enter": (s, d) => {
      d(s.tr.replaceSelectionWith(n.break.create()));
      return true;
    },
  };
  view = new EditorView(document.querySelector("main"), {
    state: EditorState.create({
      doc: initial,
      plugins: [
        history(),
        keymap(bindings),
        keymap(baseKeymap),
        tableEditing(),
      ],
    }),
    dispatchTransaction(tr) {
      view.updateState(view.state.apply(tr));
      refresh();
    },
    handlePaste(v, event) {
      const text = event.clipboardData?.getData("text/plain");
      if (text) {
        const tr = v.state.tr;
        text.split(/\r\n?|\n/).forEach((line, i) => {
          if (i) tr.replaceSelectionWith(n.break.create());
          if (line) tr.insertText(line);
        });
        v.dispatch(tr);
      }
      return true;
    },
    handleDrop: () => true,
    handleClick: (_, pos, event) => {
      if (event.target.closest("a")) event.preventDefault();
      return false;
    },
  });
  for (const [type, label, title, css] of [
    [m.bold, "B", t("Жирный", "Bold"), "font-weight:800"],
    [m.italic, "I", t("Курсив", "Italic"), "font-style:italic"],
    [
      m.underline,
      "U",
      t("Подчеркнуть", "Underline"),
      "text-decoration:underline",
    ],
    [m.strike, "S", t("Зачеркнуть", "Strike"), "text-decoration:line-through"],
  ])
    button(
      label,
      title,
      () => run(toggleMark(type)),
      () => active(type),
    ).style.cssText = css;
  menu(
    t("Абзац", "Block"),
    [
      ["p", t("Текст", "Normal")],
      ["h1", "H1"],
      ["h2", "H2"],
      ["h3", "H3"],
      ["quote", t("Цитата", "Quote")],
    ],
    (tag) => {
      if (tag === "quote")
        run(
          view.state.selection.$from.node(-1)?.type === n.quote
            ? lift
            : wrapIn(n.quote),
        );
      else run(setBlockType(n.paragraph, { tag }));
    },
  );
  menu(
    "↔",
    [
      ["left", t("Слева", "Left")],
      ["center", t("По центру", "Center")],
      ["right", t("Справа", "Right")],
    ],
    (align) => {
      const {
        tr,
        doc,
        selection: { from, to },
      } = view.state;
      doc.nodesBetween(from, to, (node, pos) => {
        if (node.type === n.paragraph)
          tr.setNodeMarkup(pos, null, { ...node.attrs, align });
      });
      view.dispatch(tr);
      view.focus();
    },
  );
  const reset = ["reset", t("Обычный", "Default")];
  menu(
    t("Размер", "Size"),
    [reset, ...[9, 11, 13, 16, 20, 24].map((x) => [x + "pt", String(x)])],
    (v) => attribute(m.size, v),
  );
  menu(
    t("Цвет", "Color"),
    [
      reset,
      ["#164eaa", t("Синий", "Blue")],
      ["#a61b29", t("Красный", "Red")],
      ["#116438", t("Зелёный", "Green")],
      ["#663399", t("Фиолетовый", "Purple")],
    ],
    (v) => attribute(m.color, v),
  );
  menu(
    t("Фон", "Highlight"),
    [
      reset,
      ["#fff2a8", t("Жёлтый", "Yellow")],
      ["#d2efdc", t("Зелёный", "Green")],
      ["#dbeafe", t("Голубой", "Blue")],
    ],
    (v) => attribute(m.highlight, v),
  );
  for (const [symbol, title, cmd] of [
    ["• ≡", t("Список", "Bullets"), list(n.bullet)],
    ["1 ≡", t("Нумерация", "Numbering"), list(n.number)],
    ["⇤", t("Уменьшить отступ", "Outdent"), liftListItem(n.item)],
    ["⇥", t("Увеличить отступ", "Indent"), sinkListItem(n.item)],
    ["↶", t("Отменить", "Undo"), undo],
    ["↷", t("Повторить", "Redo"), redo],
  ])
    button(symbol, title, () => run(cmd));
  button(t("Ссылка", "Link"), t("Ссылка", "Link"), link);
  const tables = [
    insertTable,
    addRowAfter,
    addColumnAfter,
    deleteRow,
    deleteColumn,
    deleteTable,
  ];
  menu(
    t("Таблица", "Table"),
    [
      "Вставить 2×2",
      "Добавить строку",
      "Добавить столбец",
      "Удалить строку",
      "Удалить столбец",
      "Удалить таблицу",
    ].map((ru, i) => [
      String(i),
      t(
        ru,
        [
          "Insert 2×2",
          "Add row",
          "Add column",
          "Remove row",
          "Remove column",
          "Remove table",
        ][i],
      ),
    ]),
    (v) => (v === "0" ? insertTable() : run(tables[Number(v)])),
  );
  button("Tx", t("Очистить оформление", "Clear formatting"), () => {
    const {
      tr,
      selection: { from, to },
    } = view.state;
    view.dispatch(tr.removeMark(from, to).setStoredMarks([]));
    view.focus();
  });
  refresh();
  view.focus();
};
window.editorResult = () =>
  !bar.hidden || view.composing
    ? null
    : view.state.doc.eq(initial)
      ? ""
      : serialize() || "<p></p>";
