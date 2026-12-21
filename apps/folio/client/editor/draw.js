// Draws a Content into the page, changing only what differs, and translates
// between places in the document and places in the DOM.

const blockTags = { h1: "h1", h2: "h2", h3: "h3", quote: "blockquote", code: "pre" };

// One run as a node. Text is only ever set as text, never parsed.
const makeRun = (run) => {
  const text = document.createTextNode(run.text);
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

const styleParagraph = (element, { block, align, indent, suggested }) => {
  element.className = ["bullet", "number"].includes(block) ? block : "";
  element.style.textAlign = ["center", "right", "justify"].includes(align) ? align : "";
  const level = Math.min(Math.max(parseInt(indent, 10) || 0, 0), 8);
  if (level) element.dataset.indent = level; else delete element.dataset.indent;
  // A line break has nothing to draw, so its paragraph shows what is proposed.
  if (suggested) {
    element.classList.add("suggested", ...Object.keys(suggested).map((kind) => `break-${kind}`));
    element.dataset.suggestions = JSON.stringify(Object.values(suggested).flat());
  } else delete element.dataset.suggestions;
};

// Bring a paragraph's element up to date with `next`, reusing what it can.
const fillParagraph = (element, old, next) => {
  styleParagraph(element, next.style);
  const { runs } = next;
  // An empty paragraph holds a <br> so that it has a height and takes a caret.
  if (!old.length) element.replaceChildren();
  let head = 0;
  while (head < runs.length && head < old.length && runs[head].key === old[head].key) head++;
  let tail = 0;
  while (tail < runs.length - head && tail < old.length - head && runs[runs.length - 1 - tail].key === old[old.length - 1 - tail].key) tail++;
  const middle = runs.slice(head, runs.length - tail).map(makeRun);
  for (const { node } of old.slice(head, old.length - tail)) node.remove();
  const after = tail ? old[old.length - tail].node : null;
  for (const { node } of middle) element.insertBefore(node, after);
  next.nodes = [...old.slice(0, head), ...middle, ...(tail ? old.slice(-tail) : [])];
  next.nodes.forEach(({ text }, index) => { if (text.data !== runs[index].text) text.data = runs[index].text; });
  if (!runs.length) element.append(document.createElement("br"));
};

// `spoiled` holds the paragraphs whose elements the browser changed by itself.
const drawContent = (root, old, next, spoiled) => {
  const before = old ? old.paragraphs : [];
  const after = next.paragraphs;
  const same = (a, b) => a.key === b.key && !spoiled.has(a);
  let head = 0;
  while (head < before.length && head < after.length && same(before[head], after[head])) head++;
  let tail = 0;
  while (tail < before.length - head && tail < after.length - head && same(before[before.length - 1 - tail], after[after.length - 1 - tail])) tail++;
  const keep = (a, b) => { b.element = a.element; b.nodes = a.nodes; b.element.paragraph = b; };
  for (let i = 0; i < head; i++) keep(before[i], after[i]);
  for (let i = 1; i <= tail; i++) keep(before[before.length - i], after[after.length - i]);
  const stale = before.slice(head, before.length - tail);
  const end = tail ? after[after.length - tail].element : null;
  after.slice(head, after.length - tail).forEach((paragraph, index) => {
    const tag = blockTags[paragraph.style.block] ?? "p";
    const reuse = stale[index];
    if (reuse && !spoiled.has(reuse) && reuse.element.localName === tag) {
      paragraph.element = reuse.element;
      fillParagraph(paragraph.element, reuse.nodes, paragraph);
    } else {
      paragraph.element = document.createElement(tag);
      paragraph.element.dir = "auto";
      fillParagraph(paragraph.element, [], paragraph);
      if (reuse) reuse.element.replaceWith(paragraph.element);
      if (!paragraph.element.isConnected || paragraph.element.parentNode !== root) root.insertBefore(paragraph.element, end);
    }
    paragraph.element.paragraph = paragraph;
  });
  for (const paragraph of stale.slice(after.length - tail - head)) paragraph.element.remove();
};

// After the browser has rearranged the page itself, put back exactly the
// elements that should be there.
const restoreOrder = (root, content) => {
  const wanted = content.paragraphs.map((paragraph) => paragraph.element);
  if (wanted.length !== root.childNodes.length || wanted.some((element, index) => root.childNodes[index] !== element)) root.replaceChildren(...wanted);
};

const textNodes = (element) => {
  const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
  const found = [];
  while (walker.nextNode()) found.push(walker.currentNode);
  return found;
};

// The document position of a DOM place, or null when it is outside the text.
const positionOf = (root, content, node, offset) => {
  if (node === root) return offset < root.childNodes.length ? root.childNodes[offset].paragraph?.start ?? 0 : content.size;
  let element = node;
  while (element && element.parentNode !== root) element = element.parentNode;
  const paragraph = element?.paragraph;
  if (!paragraph) return null;
  let count = 0;
  if (node.nodeType === Node.TEXT_NODE) {
    for (const text of textNodes(element)) {
      if (text === node) return paragraph.start + count + scalarCount(text.data.slice(0, offset));
      count += scalarCount(text.data);
    }
  }
  const range = document.createRange();
  range.setStart(element, 0);
  range.setEnd(node, offset);
  return paragraph.start + Math.min(paragraph.size, scalarCount(range.toString()));
};

// The DOM place for a position, inside a text node when there is one.
const pointAt = (content, position) => {
  const paragraph = content.paragraphs[content.indexAt(position)];
  let left = Math.min(position - paragraph.start, paragraph.size);
  for (const [index, { text }] of paragraph.nodes.entries()) {
    const size = scalarCount(text.data);
    if (left <= size && (left > 0 || index === 0)) return [text, unitsFor(text.data, left)];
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

// Where a caret at a position would be on the screen.
const caretBox = (content, position) => {
  const range = rangeBetween(content, position, position);
  const box = range.getClientRects()[0];
  if (box && box.height) return box;
  const element = content.paragraphs[content.indexAt(position)].element;
  const around = element.getBoundingClientRect();
  const style = getComputedStyle(element);
  const height = Math.min(parseFloat(style.lineHeight) || around.height, around.height);
  return new DOMRect(around.left + parseFloat(style.paddingLeft), around.top + parseFloat(style.paddingTop), 0, height);
};
