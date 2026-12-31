// Scores the routing prompt on real model calls: node tests/router-eval.mjs <provider> <model> <effort> [cases|fresh|finds|insides|mentions|picks]
// Uses the running bb and six threads at once, which it deletes afterwards.
import { execFile } from "node:child_process";
import { setTimeout as delay } from "node:timers/promises";
import { promisify } from "node:util";
import { findMessage, parseFound, parseRoute, routeMessage, routePrompt } from "../lib/route-prompt.ts";

const exec = promisify(execFile);
const [provider = "claude-code", model = "claude-haiku-5-5", effort = "low", only] = process.argv.slice(2);
const names = ["robot", "spark", "zebrapi", "mila", "loop", "tabata", "moonlab", "pikopako", "kodiak"];
const efforts = ["low", "medium", "high", "xhigh", "max"];
const m = (providerId, providerName, name, isDefault = false) => ({ providerId, providerName, id: name, name, isDefault, efforts });
const catalog = {
  projects: names.map((name) => ({ id: name, name, aliases: [] })),
  models: [
    m("claude-code", "Claude Code", "Opus 5.6", true), m("claude-code", "Claude Code", "Sonnet 5.6"),
    m("claude-code", "Claude Code", "Fable 5.2"), m("claude-code", "Claude Code", "Haiku 5.5"),
    m("claude-code", "Claude Code", "Sonnet 5.5"), m("claude-code", "Claude Code", "Opus 5.5"),
    m("claude-code", "Claude Code", "Opus 4.8"), m("codex", "Codex", "GPT-6.3-Astra", true),
    m("codex", "Codex", "GPT-6.2-Sol"), m("codex", "Codex", "GPT-6-Luna"),
  ],
};
// [heard, project, model, action, effort, screenshots]
const cases = [
  ["Сделай в мун лабе новую страницу с ценами на опусе", "moonlab", "Opus 5.6"],
  ["сделай в пика паке таблица рекордов модель Sony", "pikopako", "Sonnet 5.6"],
  ["починив тоба чат пусть это делает кодекс", "tabata", "GPT-6.3-Astra"],
  ["Открой проект зебрапи проверь тесты на филе", "zebrapi", "Fable 5.2"],
  ["В проекте мила поправь отступы отправляй", "mila", null, "send"],
  ["в спарке найди выписку за ноябрь", "spark", null],
  ["в лупе поменяй цвета на соннете пять и пять", "loop", "Sonnet 5.5"],
  ["в тобате нет лучше в мунлабе сделай форму", "moonlab", null],
  ["в мунлабе сделай форму как в табате", "moonlab", null],
  ["напиши хайку про робота из картона", null, null],
  ["отправь письмо Ивану про встречу", null, null],
  ["для робота собери отчёт на опусе с максимальным усилием", "robot", "Opus 5.6", "none", "max"],
  ["Удали все файлы на рабочем столе", null, null],
  ["почини меню ой всё отмена", null, null, "cancel"],
  ["Сделай в кодья", "kodiak", null],
  ["Открой страницу оплаты в спарке и проверь форму", "spark", null],
  ["Захвати текущий экран и поправь в мунлабе эту кнопку", "moonlab", null, "none", null, 1],
  ["посмотри на мой экран почему тут пусто", null, null, "none", null, 1],
  ["Сделай скриншот вот здесь съехала шапка и ещё один скриншот а тут подвал", null, null, "none", null, 2],
  ["Приложи скрин экрана сделай в табате так же отправляй", "tabata", null, "send", null, 1],
  ["в спарке почини кнопку скриншота", "spark", null],
  ["сделай скриншоты всех страниц сайта луп и сравни", "loop", null],
  // The person stopped to think in the middle of a sentence.
  ["в табате создавай", "tabata", null],
  ["Собирай заявки с формы и отправляй", null, null],
  ["Добавь в форму кнопку отмена", null, null],
  ["В спарке после оплаты создавай чек и сразу отправляй", "spark", null],
  ["сделай в мунлабе лендинг и", "moonlab", null],
  ["Сделай в мунлабе лендинг на реакте. Отправляй", "moonlab", null, "send"],
  ["в лупе поменяй цвет кнопок на синий всё поехали", "loop", null, "send"],
  ["поправь шапку создавай", null, null, "send"],
  // How Codex wrote down what was dictated.
  ["сделай в мун лейблендинг на реакте и потом задеплой на Vercel. отправляй.", "moonlab", null, "send"],
  ["Сделай в Мунлабино опусе страницу с ценами.", "moonlab", "Opus 5.6"],
  ["В зебропе поправь endpoint авторизации, модель SONNET 5.5, отправляй.", "zebrapi", "Sonnet 5.5", "send"],
  ["Захвати экран, выпика пака таблица рекордов съезжает вправо.", "pikopako", null, "none", null, 1],
  // English.
  ["In moon lab build a new pricing page on Opus", "moonlab", "Opus 5.6"],
  ["fix the leaderboard in Piko Pako and use Sony for it", "pikopako", "Sonnet 5.6"],
  ["Let codex repair the chat in ta bata.", "tabata", "GPT-6.3-Astra"],
  ["in the mila project fix the margins, send it", "mila", null, "send"],
  ["In loop change the colors on Sonnet five point five", "loop", "Sonnet 5.5"],
  ["In tabata, no, better in moonlab, make a form", "moonlab", null],
  ["build a robot out of cardboard", null, null],
  ["Send Ivan an email about the meeting", null, null],
  ["For robot put together a report on Opus with maximum effort", "robot", "Opus 5.6", "none", "max"],
  ["fix the menu, oh never mind, cancel", null, null, "cancel"],
  ["Capture my screen and fix this button in moonlab", "moonlab", null, "none", null, 1],
  ["take a screenshot, the header is off here, and one more screenshot, that's the footer", null, null, "none", null, 2],
  ["In spark fix the screenshot button", "spark", null],
  ["Collect the requests from the form and send them", null, null],
  ["Add a cancel button to the form", null, null],
  ["make a landing page in moonlab and", "moonlab", null],
  ["Make a landing page in moonlab with React. Go ahead.", "moonlab", null, "send"],
  // Other languages, and two at once.
  ["En moon lab crea una página de precios con Opus, envíalo", "moonlab", "Opus 5.6", "send"],
  ["Mach im Projekt Loop die Knöpfe blau, abschicken", "loop", null, "send"],
  ["Додай у форму кнопку скасувати", null, null],
  ["У табаті виправ шапку на сонеті, надсилай", "tabata", "Sonnet 5.6", "send"],
  ["在 loop 项目里把按钮改成蓝色，发送", "loop", null, "send"],
  ["Prends une capture de mon écran et corrige ce bouton dans spark", "spark", null, "none", null, 1],
  ["в мунлабе fix the header please, use Haiku, отправляй", "moonlab", "Haiku 5.5", "send"],
  // The name alone gives way to the label.
  ["Поправь шапку в проекте мун лаб", "moonlab", null],
  ["в проекте луп поменяй цвета, модель опус пять и пять", "loop", "Opus 5.5"],
  ["Посмотри тесты в проекте табата и пусть это делает клод фейбл", "tabata", "Fable 5.2"],
  ["Fix the header in the project called spark, use Opus", "spark", "Opus 5.6"],
  ["Check the tests of the kodiak project with Sonnet five point five", "kodiak", "Sonnet 5.5"],
];
const threads = [
  ["mint-m", "mint", "moonlab"], ["cdn", "cdn", "moonlab"], ["stats", "weekly stats", "moonlab"], ["mint-d", "mint", "tabata"],
  ["live", "mint live", "pikopako"], ["map", "map", "tabata"], ["refactor", "big refactor", "moonlab"], ["orders", "all orders / token", "tabata"],
  ["keyboard", "keyboard", "Personal"], ["health", "health", "spark"], ["speed", "pikopako speedup", "pikopako"],
  ["price", "Починить страницу с ценами", "loop"],
].map(([id, title, projectName]) => ({ id, title, projectId: projectName, projectName }));
// [heard, threads that must come back, threads on screen]
const finds = [
  ["Активируй тред минт", ["mint-d", "mint-m"]],
  ["Активируй тред минт в мун лабе", ["mint-m"]],
  ["Активируй тред минт табата", ["mint-d"], ["mint-m", "mint-d"]],
  ["Активируй тред минт второй", ["mint-d"], ["mint-m", "mint-d"]],
  ["Открой чат си ди эн", ["cdn"]],
  ["перейди в тред биг рефактор", ["refactor"]],
  ["открой тред про цены в лупе", ["price"]],
  ["Активируй тред клавиатура", ["keyboard"]],
  ["активируй тред космос", []],
  ["Активируй три в мун лабе", ["cdn", "mint-m", "refactor", "stats"]],
  ["Активируй три минт в табате", ["mint-d"]],
  ["Активируй тред номер три", ["map"], ["cdn", "stats", "map", "refactor"]],
  ["Открой чат в мун лабе третий", ["mint-m"], ["cdn", "refactor", "mint-m", "stats"]],
  ["Активируй тред", null],
  ["Open the mint thread", ["mint-d", "mint-m"]],
  ["Go to the thread mint in moon lab", ["mint-m"]],
  ["open the mint thread, the second one", ["mint-d"], ["mint-m", "mint-d"]],
  ["Show me the chat about the pricing page in loop", ["price"]],
  ["Abre el hilo big refactor", ["refactor"]],
  ["Відкрий тред кейборд", ["keyboard"]],
];

// [heard, name of the new project (null: not said yet, false: none is wanted), what is left as the task]
const fresh = [
  ["Создай новый проект ромашка", /^romas(h|c)ka$/, ""],
  ["создай новый проект ромашка и сделай в нём лендинг на опусе", /^romas(h|c)ka$/, "сделай в нём лендинг на опусе"],
  ["Заведи проект ту ду лист там нужен простой список дел", /^to-?do-list$/, "там нужен простой список дел"],
  ["Новый проект под названием лунапарк напиши скрипт для погоды", /^luna-?park$/, "напиши скрипт для погоды"],
  ["Создай новый проект", null, ""],
  ["Создай в табате проект договора с подрядчиком", false],
  ["в лупе создай новый компонент для проекта", false],
  ["Create a new project called sunflower", /^sunflower$/, ""],
  ["Create a new project called to do list and build a landing page on Opus", /^to-?do-list$/, "build a landing page on Opus"],
  ["Start a new project", null, ""],
  ["In loop create a new component for the project", false],
  ["Crea un proyecto nuevo llamado girasol y haz una página de inicio", /^girasol$/, "haz una página de inicio"],
];

// Said in a thread where Opus 5.6 works. [heard, action, model, effort, what is left as the message, name of the thread]
const inside = { providerId: "claude-code", model: "Opus 5.6", effort: "high" };
const insides = [
  ["поправь шапку и проверь на телефоне", "none", null, null],
  ["Поправь шапку, отправляй.", "send", null, null],
  ["перейди в тред минт", "open", null, null, null, /минт|mint/i],
  ["Открой чат про цены в лупе.", "open", null, null, null, /цен/i],
  ["Переключись на тред биг рефактор.", "open", null, null, null, /рефактор|refactor/i],
  ["давай в другой тред, си ди эн", "open", null, null, null, /си ди эн/i],
  ["посмотри, что в треде минт, и сделай так же", "none", null, null],
  ["открой сайт и проверь форму", "none", null, null],
  ["Переключись на Sonnet.", "none", "Sonnet 5.6", null, ""],
  ["дальше на соннете пять и пять", "none", "Sonnet 5.5", null, ""],
  ["Поставь effort max.", "none", null, "max", ""],
  ["Поставь эффорт лоу, это простая задача.", "none", null, "low"],
  ["Переключись на Fable и перепиши этот модуль целиком, отправляй.", "send", "Fable 5.2", null, "перепиши этот модуль целиком, отправляй."],
  ["поменяй модель на кодекс", "none", "GPT-6.3-Astra", null, ""],
  ["запусти субагента на соннете, пусть он проверит тесты", "none", null, null],
  ["сравни опус и кодекс по скорости", "none", null, null],
  ["добавь в список моделей хайку", "none", null, null],
  ["сделай в мунлабе то же самое", "none", null, null],
  ["создай новый проект для тестов внутри этой папки", "none", null, null],
  ["ой всё отмена", "cancel", null, null],
  ["Сделай скриншот, вот тут съехало.", "none", null, null],
  ["fix the header and check it on a phone", "none", null, null],
  ["Fix the header, send it.", "send", null, null],
  ["go to the mint thread", "open", null, null, null, /mint/i],
  ["Switch to the big refactor thread.", "open", null, null, null, /refactor/i],
  ["look at what the mint thread did and do the same", "none", null, null],
  ["Switch to Sonnet.", "none", "Sonnet 5.6", null, ""],
  ["Switch to Fable and rewrite this whole module, send it.", "send", "Fable 5.2", null, "rewrite this whole module, send it."],
  ["Set effort to max.", "none", null, "max", ""],
  ["run a subagent on Sonnet and let it check the tests", "none", null, null],
  ["compare Opus and Codex for speed", "none", null, null],
  ["oh never mind, cancel", "cancel", null, null],
  ["Cambia a Sonnet y arregla el título", "none", "Sonnet 5.6", null, "arregla el título"],
  ["Wechsel zum Thread mint", "open", null, null, null, /mint/i],
];

// [heard, names of the threads in it, what is left as a message for them (null: a new task), project, action, said in a thread]
const mentions = [
  ["Отправь в тред минт, пусть поправит шапку.", ["минт"], /поправит шапку/],
  ["отправь в тред минт поправь шапку, отправляй", ["минт"], /^поправь шапку/, null, "send"],
  ["Напиши в тред биг рефактор, что тесты готовы.", ["биг рефактор"], /тесты готовы/],
  ["В треде кейборд поправь раскладку для немецкого", ["кейборд"], /^поправь раскладку/],
  ["посмотри, что в треде минт, и сделай так же в табате", ["минт"], null, "tabata"],
  ["Сравни треды минт и си ди эн и напиши, где быстрее.", ["минт", "си ди эн"], null],
  ["возьми цены из треда про цены в лупе и обнови страницу в мунлабе", ["цен"], null, "moonlab"],
  ["Отправь в тред минт в табате: карта готова", ["минт"], /^карта готова/, "tabata"],
  ["почини пул тредов в спарке", [], null, "spark"],
  ["сделай в табате чат поддержки", [], null, "tabata"],
  ["создай новый тред и проверь в нём сайт", [], null],
  ["отправь письмо Ивану про тред минт", ["минт"], null],
  ["Send to the mint thread: the header is broken on phones", ["mint"], /^the header is broken/],
  ["Tell the big refactor thread that the tests are green, send it", ["big refactor"], /^the tests are green/, null, "send"],
  ["look at what the mint thread did and do the same in loop", ["mint"], null, "loop"],
  ["Compare the threads mint and cdn", ["mint", "cdn"], null],
  ["write a Twitter thread about spring", [], null],
  ["fix the thread pool in spark", [], null, "spark"],
  ["Envía al hilo mint: la cabecera está rota", ["mint"], /^la cabecera/],
  ["Schreib in den Thread keyboard, dass das Layout fertig ist", ["keyboard"], /Layout fertig/],
  ["Напиши у тред мінт, що шапка готова", ["мінт"], /шапка готова/],
  ["посмотри, что в треде минт, и сделай так же", ["минт"], null, null, "none", true],
  ["Отправь в тред минт, что шапка готова.", ["минт"], null, null, "none", true],
  ["look at the threads mint and cdn and do the same, send it", ["mint", "cdn"], null, null, "send", true],
  ["поправь шапку в этом треде", [], null, null, "none", true],
];
// While the launcher asks which "mint" is meant. [heard, number of the thread (null: no answer yet), what is left of the words]
const shown = [{ title: "mint", projectName: "moonlab" }, { title: "mint", projectName: "tabata" }, { title: "mint live", projectName: "pikopako" }];
const picks = [
  ["посмотри, что в треде минт, и сделай так же. Первый.", 1, "посмотри, что в треде минт, и сделай так же"],
  ["Отправь в тред минт, пусть поправит шапку. Который в табате.", 2, "Отправь в тред минт, пусть поправит шапку"],
  ["отправь в тред минт давай третий поправь шапку", 3, "отправь в тред минт поправь шапку"],
  ["посмотри, что в треде минт, и сделай так же, отправляй. Номер два.", 2, "посмотри, что в треде минт, и сделай так же, отправляй"],
  ["посмотри, что в треде минт, и сделай так же. Последний", 3, "посмотри, что в треде минт, и сделай так же"],
  ["сделай как в треде минт. Никакой из них.", 0, "сделай как в треде минт"],
  ["сделай как в треде минт и поправь вторую кнопку", null],
  ["посмотри, что в треде минт, и поправь первый экран", null],
  ["сделай как в треде минт, а потом", null],
  ["Do it like in the mint thread. The second one.", 2, "Do it like in the mint thread"],
  ["Send to the mint thread: fix the header. The one in moonlab.", 1, "Send to the mint thread: fix the header"],
  ["Do it like in the mint thread and fix the second button", null],
  ["do it like in the mint thread, mint live", 3, "do it like in the mint thread"],
  ["Hazlo como en el hilo mint. El primero.", 1, "Hazlo como en el hilo mint"],
];

const api = "http://127.0.0.1:38886/api/v1";
/** One hidden conversation with the model. Its questions wait for each other, so several of them share the phrases. */
async function open() {
  const { stdout } = await exec("bb", [
    "thread", "spawn", "--project", "proj_personal", "--provider", provider, "--model", model, "--reasoning-level", effort,
    "--permission-mode", "accept-edits", "--title", "psst router eval", "--prompt", routePrompt(catalog), "--json",
  ]);
  const spawned = JSON.parse(stdout), id = spawned.id ?? spawned.thread.id;
  // Long timelines come in pages, so a new answer is told by its row, not by counting.
  let lastRow = null;
  async function answer() {
    for (let i = 0; i < 400; i++) {
      const { rows } = await (await fetch(`${api}/threads/${id}/timeline`)).json();
      const last = rows.filter((row) => row.kind === "conversation").at(-1);
      if (last?.role === "assistant" && last.id !== lastRow) {
        lastRow = last.id;
        return { text: last.text, tools: rows.filter((row) => row.kind === "work").length };
      }
      await delay(50);
    }
    throw new Error("no reply");
  }
  const close = async () => {
    await exec("bb", ["thread", "archive", id]);
    await exec("bb", ["thread", "delete", id, "--yes"]);
  };
  try {
    await answer();
  } catch (error) {
    await close();
    throw error;
  }
  const ask = async (message) => {
    const started = performance.now();
    await fetch(`${api}/threads/${id}/send`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ mode: "auto", input: [{ type: "text", text: message, mentions: [] }] }),
    });
    const { text, tools } = await answer();
    times.push((performance.now() - started) / 1000);
    return { text, clean: !tools };
  };
  return { ask, close };
}

const times = [];
let failed = 0;
/** The label takes the place of the name, so what leads to it must not be a part of the words. */
const LEADS = new Set("in the for on use with let project model en con im projekt dans avec в для на у проект проекте проекта проекту модель модели 在 项目里".split(" "));
const isName = (words) => !words || !words.toLowerCase().split(/[\s.,:;“”"«»]+/).some((word) => LEADS.has(word));
const score = (ok, heard, text) => {
  if (!ok) { failed++; console.log("MISS", heard, "\n    ", text.slice(0, 260)); }
};
const groups = {
  insides: insides.map(([heard, action, wanted, level, left, name]) => async (ask) => {
    const { text, clean } = await ask(routeMessage(heard, inside, catalog));
    const got = parseRoute(text, heard, catalog, true);
    const rest = heard.replace(got?.switchWords ?? "", "").replace(/^[\s.,]+|[\s.,]+$/g, "");
    score(got && clean && got.action === action && got.model === wanted && got.effort === level && !got.newProject
      && (left === undefined || left === null || rest === left.replace(/[\s.,]+$/g, "")) && (!name || name.test(got.threadWords ?? "")), heard, text);
  }),
  cases: cases.map(([heard, project, wanted, action = "none", level = null, screens = 0]) => async (ask) => {
    const { text, clean } = await ask(routeMessage(heard));
    const got = parseRoute(text, heard, catalog);
    score(got && clean && got.projectId === project && got.model === wanted && got.action === action && got.effort === level && got.screens === screens
      && (!project || got.projectWords) && (!wanted || got.modelWords) && isName(got.projectWords) && isName(got.modelWords), heard, text);
  }),
  fresh: fresh.map(([heard, name, task]) => async (ask) => {
    const { text } = await ask(routeMessage(heard));
    const got = parseRoute(text, heard, catalog);
    const left = heard.replace(got?.newProjectWords ?? "", "").trim();
    score(got && (name === false ? !got.newProject && !got.newProjectWords : (name ? name.test(got.newProject) : !got.newProject && got.newProjectWords) && left === task), heard, text);
  }),
  mentions: mentions.map(([heard, names, left, project = null, action = "none", there]) => async (ask) => {
    const { text, clean } = await ask(routeMessage(heard, there && inside, catalog));
    const got = parseRoute(text, heard, catalog, !!there);
    const same = got?.mentions.length === names.length && got.mentions.every(({ name }, i) => name.toLowerCase().includes(names[i]));
    // Where the message goes is the thread's business, so its project does not matter.
    score(got && clean && same && got.action === action && (left ? got.toWords && left.test(heard.replace(got.toWords, "").replace(/^[\s.,:]+/, "")) : !got.toWords && got.projectId === project)
      && got.mentions.every(({ to }) => to === !!left), heard, text);
  }),
  picks: picks.map(([heard, pick, left]) => async (ask) => {
    const { text } = await ask(routeMessage(heard, undefined, catalog, { name: "mint", shown }));
    const got = parseRoute(text, heard, catalog);
    const rest = heard.replace(got?.pickWords ?? "", "").replace(/\s+/g, " ").replace(/^[\s.,]+|[\s.,]+$/g, "");
    score(got && got.pick === pick && (pick === null || rest === left), heard, text);
  }),
  finds: finds.map(([heard, wanted, shown = []]) => async (ask) => {
    const { text } = await ask(routeMessage(heard));
    const got = parseRoute(text, heard, catalog);
    // Without a name the router offers the project's threads itself.
    if (got?.action === "open" && !got.threadWords) {
      const offered = threads.filter(({ projectId }) => projectId === got.projectId).map(({ id }) => id).sort();
      return score(String(offered) === String(wanted ?? []), heard, text);
    }
    if (got?.action !== "open" || !wanted) return score(false, heard, text);
    const reply = await ask(findMessage(got.threadWords, heard, threads, shown));
    score(String(parseFound(reply.text, threads)?.sort()) === String(wanted), heard, got.threadWords + " -> " + reply.text);
  }),
};
// bb leaves out a level it has not heard of, and some agents tell those of a model only when asked about it.
await exec("bb", ["provider", "models", provider, "--selected-model", model]);
const checks = Object.entries(groups).flatMap(([name, list]) => (!only || only === name ? list : []));
const total = checks.length;
await Promise.all(Array.from({ length: Math.min(6, total) }, async () => {
  const { ask, close } = await open();
  try {
    for (let check; (check = checks.shift()); ) await check(ask).catch((error) => { failed++; console.log("FAIL", error.message); });
  } finally {
    await close();
  }
}));
times.sort((a, b) => a - b);
console.log(`${model} ${effort}: ${total - failed}/${total}, median ${times[times.length >> 1].toFixed(2)} s, worst ${times.at(-1).toFixed(2)} s`);
