// Draws a Content into the page, changing only what differs, and translates
// between places in the document and places in the DOM.

const blockTags = { h1: "h1", h2: "h2", h3: "h3", quote: "blockquote", code: "pre" };

const documentPath = () => `/api/documents/${location.pathname.split("/")[2]}`;

const makePicture = ({ image, attributes }) => {
  const picture = document.createElement("img");
  const width = chosenWidth(attributes.width) ?? image.width;
  picture.className = "picture";
  picture.draggable = false;
  picture.width = width;
  picture.height = Math.max(1, Math.round(width * image.height / image.width));
  picture.alt = attributes.alt ?? "";
  picture.dataset.image = attributes.image;
  const source = `${documentPath()}/images/${image.hash}`;
  // It may have been uploaded to another server and be on its way here. If that
  // server was lost first, the browser that added it still has a copy.
  let tries = 0;
  picture.onload = () => picture.classList.remove("missing");
  picture.onerror = () => {
    picture.classList.add("missing");
    if (tries++ < 40) setTimeout(() => { if (picture.isConnected) picture.src = `${source}?try=${tries}`; }, Math.min(30_000, 1000 * 2 ** tries));
  };
  picture.src = source;
  return picture;
};

// One run as a node. Text is only ever set as text, never parsed.
const makeRun = (run) => {
  const text = run.image ? makePicture(run) : isWhole(run) ? makeNoteMark(run) : document.createTextNode(run.text);
  let node = text;
  const wrap = (tag, className) => {
    const element = document.createElement(tag);
    if (className) element.className = className;
    element.append(node);
    node = element;
    return element;
  };
  const { attributes } = run;
  if (attributes.code) wrap("code");
  if (attributes.bold) wrap("strong");
  if (attributes.italic) wrap("em");
  if (attributes.underline) wrap("u");
  if (attributes.strike) wrap("s");
  if (colours.includes(attributes.color)) wrap("span", `color-${attributes.color}`);
  if (colours.includes(attributes.highlight)) wrap("mark", `highlight-${attributes.highlight}`);
  const address = attributes.link && safeLink(attributes.link);
  if (address) {
    const link = wrap("a");
    link.href = address;
    link.target = "_blank";
    link.rel = "noopener noreferrer nofollow";
    link.title = address;
  }
  // Only an old version from the server is drawn with these.
  for (const [fate, tag] of [["added", "ins"], ["accepted", "ins"], ["removed", "del"], ["restyled", "span"]]) {
    const by = attributes[`change:${fate}`];
    if (by) wrap(tag, `change ${fate} peer-${(parseInt(by, 10) || 0) % 8}`).title = `${fate} by ${by.slice(by.indexOf(" ") + 1)}`;
  }
  const threads = Object.keys(attributes).filter((name) => name.startsWith("comment:")).map((name) => name.slice(8));
  if (threads.length) wrap("span", "anchor").dataset.threads = JSON.stringify(threads);
  // Elements that also say what they are to someone who cannot see the marks.
  // The overlay adds whose they are.
  const suggested = suggestionsIn(attributes) ?? {};
  for (const [kind, tag] of [["format", "span"], ["insert", "ins"], ["delete", "del"]]) {
    if (suggested[kind]) wrap(tag, `suggested suggested-${kind}`).dataset.suggestions = JSON.stringify(suggested[kind]);
  }
  return { node, text, key: run.key };
};

const styleParagraph = (element, { block, align, indent, suggested, restyled, note, number }) => {
  element.className = ["bullet", "number"].includes(block) ? block : "";
  if (note) { element.className = "note"; element.dataset.number = number; } else delete element.dataset.number;
  const isListed = element.className !== "";
  if (restyled) element.classList.add("change", `peer-${(parseInt(restyled, 10) || 0) % 8}`);
  if (isListed) element.setAttribute("role", "listitem"); else element.removeAttribute("role");
  element.style.textAlign = ["center", "right", "justify"].includes(align) ? align : "";
  const level = Math.min(Math.max(parseInt(indent, 10) || 0, 0), 8);
  if (level) element.dataset.indent = level; else delete element.dataset.indent;
  if (isListed) element.setAttribute("aria-level", level + 1); else element.removeAttribute("aria-level");
  // A line break has nothing to draw, so its paragraph shows what is proposed.
  if (suggested) {
    element.classList.add("suggested", ...Object.keys(suggested).map((kind) => `break-${kind}`));
    element.dataset.suggestions = JSON.stringify(Object.values(suggested).flat());
  } else {
    delete element.dataset.suggestions;
    element.removeAttribute("title");
  }
};

// Bring a paragraph's element up to date with `next`, reusing what it can.
const fillParagraph = (element, old, next) => {
  styleParagraph(element, next.style);
  const { runs } = next;
  // An empty paragraph holds a <br> so that it has a height and takes a caret,
  // and so does a last line that is empty.
  if (!old.length) element.replaceChildren();
  if (element.lastChild?.localName === "br" && !element.lastChild.atom) element.lastChild.remove();
  let head = 0;
  while (head < runs.length && head < old.length && runs[head].key === old[head].key) head++;
  let tail = 0;
  while (tail < runs.length - head && tail < old.length - head && runs[runs.length - 1 - tail].key === old[old.length - 1 - tail].key) tail++;
  const middle = runs.slice(head, runs.length - tail).map(makeRun);
  for (const { node } of old.slice(head, old.length - tail)) node.remove();
  const after = tail ? old[old.length - tail].node : null;
  for (const { node } of middle) element.insertBefore(node, after);
  next.nodes = [...old.slice(0, head), ...middle, ...(tail ? old.slice(-tail) : [])];
  next.nodes.forEach(({ text }, index) => { if (!isWhole(runs[index]) && text.data !== runs[index].text) text.data = runs[index].text; });
  if (!runs.length || runs[runs.length - 1].isBreak) element.append(document.createElement("br"));
};

const drawList = (block, old, spoiled) => {
  block.element = old?.element ?? document.createElement("div");
  block.element.className = block.notes ? "list notes" : "list";
  block.element.setAttribute("role", "list");
  if (block.notes) block.element.setAttribute("aria-label", block.notes); else block.element.removeAttribute("aria-label");
  drawBlocks(block.element, old?.paragraphs ?? [], block.paragraphs, spoiled);
};

// Draw blocks into the page, into a cell or into a list. `spoiled` holds the paragraphs and
// tables whose elements the browser changed by itself.
const drawBlocks = (root, before, after, spoiled) => {
  const intact = (block) => !spoiled.size || !(spoiled.has(block) || paragraphsOf(block).some((each) => spoiled.has(each)));
  const same = (a, b) => a.key === b.key && a.table === b.table && a.list === b.list && intact(a);
  let head = 0;
  while (head < before.length && head < after.length && same(before[head], after[head])) head++;
  let tail = 0;
  while (tail < before.length - head && tail < after.length - head && same(before[before.length - 1 - tail], after[after.length - 1 - tail])) tail++;
  const keep = (a, b) => {
    if (a.table) keepTable(a, b);
    if (a.list) b.element = a.element;
    const old = paragraphsOf(a);
    paragraphsOf(b).forEach((paragraph, index) => {
      paragraph.element = old[index].element;
      paragraph.nodes = old[index].nodes;
      paragraph.element.paragraph = paragraph;
    });
  };
  for (let i = 0; i < head; i++) keep(before[i], after[i]);
  for (let i = 1; i <= tail; i++) keep(before[before.length - i], after[after.length - i]);
  const stale = before.slice(head, before.length - tail);
  const end = tail ? after[after.length - tail].element : null;
  after.slice(head, after.length - tail).forEach((block, index) => {
    const reuse = stale[index];
    const tag = block.table || block.list ? "div" : blockTags[block.style.block] ?? "p";
    const old = reuse && !spoiled.has(reuse) && reuse.table === block.table && reuse.list === block.list && reuse.element.localName === tag ? reuse : null;
    if (block.table) drawTable(block, old, spoiled);
    else if (block.list) drawList(block, old, spoiled);
    else {
      block.element = old?.element ?? document.createElement(tag);
      block.element.dir = "auto";
      fillParagraph(block.element, old?.nodes ?? [], block);
      block.element.paragraph = block;
    }
    if (reuse && !old) reuse.element.replaceWith(block.element);
    if (block.element.parentNode !== root) root.insertBefore(block.element, end);
  });
  for (const block of stale.slice(after.length - tail - head)) block.element.remove();
};

// After the browser has rearranged the page itself, put back exactly the
// elements that should be there.
const restoreOrder = (root, content) => {
  const wanted = content.drawn.map((block) => block.element);
  if (wanted.length !== root.childNodes.length || wanted.some((element, index) => root.childNodes[index] !== element)) root.replaceChildren(...wanted);
};

// What counts towards a position: text, pictures and the numbers of notes.
const countable = (element) => {
  const accept = (node) => (node.nodeType === Node.TEXT_NODE || node.localName === "img" || node.atom ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP);
  const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, accept);
  const found = [];
  while (walker.nextNode()) found.push(walker.currentNode);
  return found;
};
const textOf = (node) => (node.nodeType === Node.TEXT_NODE ? node.data : node.localName === "br" ? noteBreak : imageChar);
const sizeOf = (node) => (node.nodeType === Node.TEXT_NODE ? scalarCount(node.data) : node.atom ? node.size : 1);

// The document position of a DOM place, or null when it is outside the text.
const positionOf = (root, content, node, offset) => {
  if (node === root && offset >= root.childNodes.length) return content.size;
  let element = node;
  while (element && element !== root && !element.paragraph) element = element.parentNode;
  if (!element) return null;
  const { paragraph } = element;
  const next = node.childNodes?.[offset];
  if (!paragraph) {
    // Between paragraphs, in a table or in the page.
    const holders = (inside) => [inside, ...inside.querySelectorAll("*")].map((each) => each.paragraph).filter(Boolean);
    if (next) return next.nodeType === Node.ELEMENT_NODE ? holders(next)[0]?.start ?? null : null;
    const last = holders(node).pop();
    return last ? last.start + last.size : null;
  }
  let count = 0;
  for (const each of countable(element)) {
    if (each === node) { count += scalarCount(each.data?.slice(0, offset) ?? ""); break; }
    const isBefore = next ? next.compareDocumentPosition(each) & Node.DOCUMENT_POSITION_PRECEDING
      : node.contains(each) || node.compareDocumentPosition(each) & Node.DOCUMENT_POSITION_PRECEDING;
    if (!isBefore) break;
    count += sizeOf(each);
  }
  return paragraph.start + Math.min(paragraph.size, count);
};

// The DOM place for a position, inside a text node when there is one. A place
// in a removed row is at the end of the last text before it.
const pointAt = (content, position) => {
  let index = content.indexAt(position);
  const wanted = content.paragraphs[index];
  while (index > 0 && !content.paragraphs[index].element) index--;
  const note = content.noteAt(position);
  const paragraph = note?.element ? note : content.paragraphs[index].element ? content.paragraphs[index] : content.visible[0];
  let left = paragraph === note ? position - note.start : paragraph === wanted ? Math.min(position - paragraph.start, paragraph.size) : paragraph === content.visible[0] && index === 0 ? 0 : paragraph.size;
  for (const [place, { text }] of paragraph.nodes.entries()) {
    const isText = text.nodeType === Node.TEXT_NODE;
    const { size } = paragraph.runs[place];
    if (left <= size && (left > 0 || place === 0)) return !isText ? [text.parentNode, [...text.parentNode.childNodes].indexOf(text) + Math.min(left, 1)] : [text, unitsFor(text.data, left)];
    left -= size;
  }
  return [paragraph.element, 0];
};

const rangeBetween = (content, from, to) => {
  const range = document.createRange();
  range.setStart(...pointAt(content, from));
  range.setEnd(...pointAt(content, to));
  return range;
};

// The boxes to colour for a selection: whole cells when it covers several, and
// otherwise the text itself, at most `most` of them.
const boxesBetween = (content, from, to, most) => {
  const cells = pickedCells(content, from, to).flat();
  if (cells.length) return cells.slice(0, most).map((cell) => cell.element.getBoundingClientRect());
  const boxes = [];
  for (let index = content.indexAt(from); index < content.paragraphs.length && boxes.length < most; index++) {
    const { element, start, size } = content.paragraphs[index];
    if (start > to) break;
    if (element) boxes.push(...rangeBetween(content, Math.max(from, start), Math.min(to, start + size)).getClientRects());
  }
  return boxes.slice(0, most);
};

// Where a caret at a position would be on the screen.
const caretBox = (content, position) => {
  const [node, offset] = pointAt(content, position);
  const box = rangeBetween(content, position, position).getClientRects()[0];
  if (box && box.height) return box;
  // After a break the caret is on the next line.
  const broken = node.childNodes[offset - 1]?.localName === "br" && node.childNodes[offset - 1];
  const beside = broken ? -1 : [node.childNodes[offset - 1], node.childNodes[offset]].findIndex((each) => each?.localName === "img" || each?.atom);
  if (beside >= 0) {
    const picture = node.childNodes[offset - 1 + beside].getBoundingClientRect();
    return new DOMRect(beside ? picture.left : picture.right, picture.top, 0, picture.height);
  }
  let element = node;
  while (!element.paragraph) element = element.parentNode;
  const around = element.getBoundingClientRect();
  const style = getComputedStyle(element);
  if (broken) { const { bottom, height } = broken.getBoundingClientRect(); return new DOMRect(around.left + parseFloat(style.paddingLeft), bottom, 0, height); }
  const height = Math.min(parseFloat(style.lineHeight) || around.height, around.height);
  return new DOMRect(around.left + parseFloat(style.paddingLeft), around.top + parseFloat(style.paddingTop), 0, height);
};
