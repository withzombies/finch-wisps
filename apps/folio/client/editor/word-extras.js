// What a Word document keeps outside its running text: comments, and formulas,
// which have a language of their own.

const longestRemark = 3500;

// Conversations, oldest message first. Nobody can write under another person's
// name, so each message begins with who said it and when.
const wordComments = async (parse) => {
  const states = new Map(named((await parse("word/commentsExtended.xml"))?.documentElement, "commentEx").map((each) => [valueOf(each, "paraId"), { parent: valueOf(each, "paraIdParent"), done: ["1", "true"].includes(valueOf(each, "done")) }]));
  const all = named((await parse("word/comments.xml"))?.documentElement, "comment").map((each) => {
    const paragraphs = [...each.getElementsByTagName("*")].filter((inner) => inner.localName === "p");
    const words = paragraphs.map((paragraph) => [...paragraph.getElementsByTagName("*")].map((part) => ({ t: part.textContent, tab: "\t", br: "\n", cr: "\n" })[part.localName] ?? "").join("")).join("\n");
    const date = new Date(valueOf(each, "date") ?? "");
    const when = isNaN(date) ? "" : `, ${date.toLocaleDateString("en-GB", { dateStyle: "long", timeZone: "UTC" })}`;
    const text = `${cleanText(valueOf(each, "author") ?? "").replaceAll("\n", " ").trim().slice(0, 100) || "Someone"}${when}:\n${cleanText(words).trim() || "(nothing that can be shown here)"}`;
    const letters = [...text];
    const names = paragraphs.map((paragraph) => valueOf(paragraph, "paraId")).filter(Boolean);
    const state = names.map((name) => states.get(name)).find(Boolean);
    return { id: valueOf(each, "id"), names, parent: state?.parent, resolved: Boolean(state?.done), parts: Array.from({ length: Math.ceil(letters.length / longestRemark) }, (_, at) => letters.slice(at * longestRemark, (at + 1) * longestRemark).join("")) };
  });
  const threads = [];
  const threadOf = new Map();
  const home = new Map();
  // An answer can stand before what it answers, so the first messages go first.
  const isAnswer = (each) => Boolean(each.parent) && all.some((other) => other !== each && other.names.includes(each.parent));
  for (const each of [...all.filter((one) => !isAnswer(one)), ...all.filter(isAnswer)]) {
    const known = isAnswer(each) ? home.get(each.parent) : undefined;
    const index = known ?? threads.push({ messages: [], resolved: each.resolved }) - 1;
    threads[index].messages.push(...each.parts);
    for (const name of each.names) home.set(name, index);
    threadOf.set(each.id, index);
  }
  return { count: all.length, threads, threadOf };
};

// A formula on one line, as one would type it.
const formula = (node) => {
  const inside = (name) => { const text = named(node, name).map(formula).join(", "); return [...text].length > 1 ? `(${text})` : text; };
  const sign = (name, usual) => valueOf(firstNamed(node, `${node.localName}Pr`, name)) ?? usual;
  switch (node.localName) {
    case "t": return node.textContent;
    case "f": return `${inside("num")}/${inside("den")}`;
    case "sSup": return `${inside("e")}^${inside("sup")}`;
    case "sSub": return `${inside("e")}_${inside("sub")}`;
    case "sSubSup": return `${inside("e")}_${inside("sub")}^${inside("sup")}`;
    case "rad": return `${named(node, "deg").map(formula).join("")}√${inside("e")}`;
    case "nary": return `${sign("chr", "∫")}${inside("sub") && `_${inside("sub")}`}${inside("sup") && `^${inside("sup")}`} ${named(node, "e").map(formula).join("")}`;
    case "d": return `${sign("begChr", "(")}${named(node, "e").map(formula).join(sign("sepChr", "|"))}${sign("endChr", ")")}`;
    case "mr": return `${named(node, "e").map(formula).join(", ")}; `;
    default: return /Pr$/.test(node.localName) ? "" : [...node.children].map(formula).join("");
  }
};
