// Tables. A table is not stored anywhere: it is what neighbouring paragraphs
// say about themselves in their `cell` attribute. Grid.elm makes the edits by
// the same rules and src/model/layout.finch, which lists them, exports by them. The
// three must agree.

const maxColumns = 50;

const cellAddress = (value) => {
  const found = /^([a-z0-9-]{1,40})\/([a-z0-9-]{1,40})\/([a-z0-9-]{1,40})$/.exec(value ?? "");
  return found && { table: found[1], row: found[2], column: found[3] };
};

// Paragraphs as blocks: each a paragraph, or a table with rows of cells of
// paragraphs. A paragraph in a removed row or column is in no block.
const layOut = (paragraphs, gone) => {
  const blocks = [];
  let open = [];
  let table = null;
  const close = () => {
    const block = open.length && makeTable(table, open, gone);
    if (block) blocks.push(block);
    open = [];
  };
  for (const paragraph of paragraphs) {
    const address = cellAddress(paragraph.style.cell);
    if (address?.table !== table) { close(); table = address?.table; }
    if (address) open.push({ ...address, paragraph }); else blocks.push(paragraph);
  }
  close();
  return blocks;
};

const makeTable = (table, entries, gone) => {
  const names = [...new Set(entries.map((entry) => entry.column))].sort();
  const columns = names.slice(0, maxColumns);
  const last = columns[columns.length - 1];
  const rows = new Map();
  const written = new Set();
  for (const { row, column, paragraph } of entries) {
    const name = column > last ? last : column;
    if (!rows.has(row)) rows.set(row, new Map());
    if (!rows.get(row).has(name)) rows.get(row).set(name, []);
    rows.get(row).get(name).push(paragraph);
    if (paragraph.size) written.add(`r${row}`).add(`c${name}`);
  }
  const removed = (name) => gone.has(`table/${table}/gone/${name}`);
  if (removed(table) && !written.size) return null;
  const across = columns.filter((name) => !removed(name) || written.has(`c${name}`));
  const down = [...rows.keys()].filter((name) => !removed(name) || written.has(`r${name}`));
  if (!across.length || !down.length) return null;
  const header = [...rows.get(down[0]).values()].flat().some((paragraph) => paragraph.style.head);
  const drawn = down.map((name) => ({ name, cells: across.map((column) => ({ name: column, address: `${table}/${name}/${column}`, paragraphs: rows.get(name).get(column) ?? [] })) }));
  for (const { cells } of drawn) for (const cell of cells) cell.drawn = inLists(cell.paragraphs);
  const cells = drawn.flatMap((row) => row.cells);
  const shape = [header, down, across, cells.map((cell) => cell.paragraphs.length)];
  const inside = cells.flatMap((cell) => cell.paragraphs);
  return { table, header, rows: drawn, cells, paragraphs: inside, key: JSON.stringify(shape) + inside.map((paragraph) => `\u0003${paragraph.key}`).join(""), element: null };
};

const paragraphsOf = (block) => (block.table || block.list ? block.paragraphs : [block]);

const isItem = (block) => !block.table && ["bullet", "number"].includes(block.style.block);

// Blocks as they are drawn: neighbouring items go into one list, so that a
// screen reader can say how many there are and which one this is.
const inLists = (blocks) => {
  const drawn = [];
  for (const block of blocks) {
    const last = drawn[drawn.length - 1];
    if (!isItem(block)) drawn.push(block);
    else if (last?.list) last.paragraphs.push(block);
    else drawn.push({ list: true, paragraphs: [block], element: null });
  }
  for (const block of drawn) if (block.list) block.key = block.paragraphs.map((each) => `\u0004${each.key}`).join("");
  return drawn;
};

const drawTable = (block, old, spoiled) => {
  if (!old) {
    block.element = document.createElement("div");
    block.element.className = "grid";
    block.element.append(document.createElement("table"));
    block.element.firstChild.append(document.createElement("tbody"));
  } else block.element = old.element;
  const body = block.element.querySelector("tbody");
  const keepOrder = (parent, element, index) => { if (parent.children[index] !== element) parent.insertBefore(element, parent.children[index] ?? null); };
  const cut = (parent, size) => { while (parent.children.length > size) parent.lastChild.remove(); };
  const before = new Map(old?.rows.map((row) => [row.name, row]));
  block.rows.forEach((row, at) => {
    const was = before.get(row.name);
    row.element = was?.element ?? document.createElement("tr");
    const cells = new Map(was?.cells.map((cell) => [cell.name, cell]));
    const tag = block.header && at === 0 ? "th" : "td";
    row.cells.forEach((cell, index) => {
      const known = cells.get(cell.name)?.element.localName === tag ? cells.get(cell.name) : null;
      cell.element = known?.element ?? document.createElement(tag);
      if (tag === "th") cell.element.scope = "col";
      if (!known?.paragraphs.length) cell.element.replaceChildren();
      drawBlocks(cell.element, known?.drawn ?? [], cell.drawn, spoiled);
      // Its last line break stands for the cell.
      cell.element.classList.toggle("proposed-insert", Boolean(cell.paragraphs[cell.paragraphs.length - 1]?.style.suggested?.insert));
      cell.element.classList.toggle("proposed-delete", cell.paragraphs.some((paragraph) => paragraph.style.gone));
      if (!cell.paragraphs.length) {
        // Nobody has made this cell yet. Going there does.
        cell.element.dataset.cell = cell.address;
        cell.element.append(document.createElement("p"));
        cell.element.firstChild.append(document.createElement("br"));
      } else delete cell.element.dataset.cell;
      keepOrder(row.element, cell.element, index);
    });
    cut(row.element, row.cells.length);
    keepOrder(body, row.element, at);
  });
  cut(body, block.rows.length);
  block.element.style.setProperty("--columns", block.rows[0].cells.length);
};

// An unchanged table, taken over from the last drawing.
const keepTable = (old, next) => {
  next.element = old.element;
  next.rows.forEach((row, at) => {
    row.element = old.rows[at].element;
    row.cells.forEach((cell, index) => { 
      const was = old.rows[at].cells[index];
      cell.element = was.element;
      cell.drawn.forEach((block, place) => { if (block.list) block.element = was.drawn[place].element; });
    });
  });
};

// The table, row number and column number of a position, or null.
const placeInTable = (content, position) => {
  const paragraph = content.paragraphs[content.indexAt(position)];
  const block = paragraph.style.cell && content.blocks.find((each) => each.table && each.paragraphs.includes(paragraph));
  if (!block) return null;
  const at = block.cells.findIndex((cell) => cell.paragraphs.includes(paragraph));
  const width = block.rows[0].cells.length;
  return { block, at, row: Math.floor(at / width), column: at % width };
};

// The cells a selection covers when it reaches from one to another.
const pickedCells = (content, from, to) => {
  if (to - from < 2 || !content.blocks.some((block) => block.table)) return [];
  const first = placeInTable(content, from);
  const last = first && placeInTable(content, to);
  if (!last || last.block !== first.block || last.at === first.at) return [];
  const [left, right] = [first.column, last.column].sort((a, b) => a - b);
  return first.block.rows.slice(first.row, last.row + 1).map((row) => row.cells.slice(left, right + 1));
};
