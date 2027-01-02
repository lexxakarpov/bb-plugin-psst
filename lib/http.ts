import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { modeOf, MODES, placesOf } from "bb-plugin-quiet-input/core";
import { addFolder, createProject, findCommands, folderOf, projectName, type Router, type Speech } from "bb-plugin-quiet-input/server";
import type { Usage } from "bb-plugin-quiet-sidebar/usage";
import { z } from "zod";
import { answer, answerAsk } from "./asks.ts";
import { attach, attachment, type Attachment } from "./attachments.ts";
import { MAX_MESSAGE, pageBefore, readStep } from "./chat.ts";
import { editMessage } from "./edit.ts";
import { explain, stopAgent } from "./errors.ts";
import { fileQuery, placeQuery, readBytes, readFile } from "./files.ts";
import { commandsQuery, findPaths, pathsQuery } from "./hints.ts";
import { type Mark, mark, mentionsIn } from "./mentions.ts";
import type { News } from "./news.ts";
import { linkTo, openInBB } from "./open.ts";
import { type Caller, mediaQuery, readImage, readPage } from "./media.ts";
import { onQueue, queueAction } from "./queue.ts";
import { findThreads, readWords } from "./reading.ts";
import { Outcomes, pullAction, resultsQuery } from "./results.ts";
import { type PsstSettings, settingsPatch } from "./settings.ts";
import type { SeenElsewhere } from "./seen.ts";
import type { State } from "./state.ts";
import type { Updates } from "./updates.ts";

const id = z.string().min(1).max(200);
const target = z.object({ threadId: id }).strict();
/** A message: words, files already uploaded through /attach, or both. */
const message = { text: z.string().trim().max(MAX_MESSAGE), attachments: z.array(attachment).max(100).default([]), marks: z.array(mark).max(200).optional() };
interface Message {
  text: string;
  attachments: Attachment[];
  /** The commands and files that were picked for the text. */
  marks?: Mark[];
}
const notEmpty = ({ text, attachments }: Message) => text !== "" || attachments.length > 0;
const heard = z.string().trim().min(1).max(8000);
const permissionMode = z.enum(MODES).optional();
/** How fast, as bb names it. */
const serviceTier = id.optional();
const createBody = z
  .strictObject({
    ...message,
    projectId: id,
    providerId: id.optional(),
    model: id.optional(),
    reasoningLevel: id.optional(),
    permissionMode,
    serviceTier,
    /** Where it works: in the folder of the project, or in a copy of its own. */
    workspace: z.enum(["folder", "worktree"]).default("folder"),
    /** On which machine. Nobody has chosen one: where bb has the project. */
    hostId: id.optional(),
    /** In the files of another thread, in place of all that. */
    environmentId: id.optional(),
    /** The thread it stands below. `reports`: that one hears how it ends. */
    parent: z.strictObject({ threadId: id, reports: z.boolean() }).optional(),
  })
  .refine((body) => !body.model === !body.providerId, "model and providerId go together")
  .refine(notEmpty, "text or attachments required");
export type CreateRequest = z.infer<typeof createBody>;

type Handler = Parameters<BbPluginApi["http"]["route"]>[2];
type Asked = Parameters<Handler>[0];
/**
 * Only the app on this Mac gets in: not through a proxy, not from another machine, and with the token where no log writes
 * it down. For an app on another Mac the plugin itself asks here, and says so (macs.ts).
 */
function fromHere({ req }: Asked) {
  const { hostname, searchParams } = new URL(req.url);
  if (hostname !== "127.0.0.1" || searchParams.has("token")) return false;
  return !!req.header("x-bb-plugin-token") && !["forwarded", "x-forwarded-for"].some((name) => req.header(name));
}
interface Services {
  state: State;
  news: News;
  router: Router;
  speech: Speech;
  usage: Usage;
  updates: Updates;
  seenElsewhere: SeenElsewhere;
  settings: () => PsstSettings;
  save: (change: z.infer<typeof settingsPatch>) => Promise<unknown>;
  /** On which Mac; null: on the machine of bb. */
  turnOff: (mac: string | null) => Promise<unknown>;
  seen: () => void;
}

const input = (state: State, { text, attachments, marks = [] }: Message) => [
  ...(text ? [{ type: "text" as const, text, mentions: mentionsIn(text, state.tags(text), marks) }] : []),
  ...attachments,
];

export async function createThread(bb: BbPluginApi, state: State, body: CreateRequest) {
  const project = state.choices.projects.find((candidate) => candidate.id === body.projectId);
  if (!project) throw new Error("bb does not have this project.");
  const hostId = body.hostId ?? project.hostId;
  const place = placesOf(project).find((one) => one.hostId === hostId);
  if (!body.environmentId && !project.personal && !place) throw new Error(body.hostId ? "This project has no folder on that machine." : "This project has no folder in bb.");
  const own = body.workspace === "worktree" && place?.repo;
  const model = state.choices.models.find(({ providerId, id }) => providerId === body.providerId && id === body.model);
  const thread = await bb.sdk.threads.spawn({
    projectId: project.id,
    environment: body.environmentId
      ? { type: "reuse", environmentId: body.environmentId }
      : project.personal
        ? { type: "host", hostId: body.hostId ?? model?.hosts[0], workspace: { type: "personal" } }
        : { type: "host", hostId: place!.hostId, workspace: own ? { type: "managed-worktree", baseBranch: { kind: "default" } } : { type: "unmanaged", path: null } },
    input: input(state, body),
    ...(body.model && body.providerId ? { providerId: body.providerId, model: body.model } : {}),
    ...(body.reasoningLevel ? { reasoningLevel: body.reasoningLevel } : {}),
    ...(body.permissionMode ? { permissionMode: body.permissionMode } : {}),
    ...(body.serviceTier ? { serviceTier: body.serviceTier } : {}),
    ...(body.parent ? { parentThreadId: body.parent.threadId, parentNotifications: body.parent.reports ? ("auto" as const) : ("off" as const) } : {}),
  });
  state.schedule(0);
  return { threadId: thread.id };
}

export function registerHttp(bb: BbPluginApi, services: Services) {
  const { state, news } = services;
  const why = (error: unknown, fallback: string) => explain(error, fallback, (id) => state.threads.find((thread) => thread.id === id)?.title);

  const caller = (c: Asked): Caller | null => {
    const [mac, pages] = [c.req.header("x-psst-mac"), c.req.header("x-psst-pages")];
    return mac && pages ? { mac, pages } : null;
  };
  const route = (method: "GET" | "POST", path: string, answer: Handler) => {
    const guarded: Handler = (c) => {
      if (!fromHere(c)) return c.json({ error: "Only Psst itself can ask here" }, 403);
      services.seen();
      return answer(c);
    };
    bb.http.route(method, path, guarded, { auth: "token" });
  };

  const post = <T>(name: string, schema: z.ZodType<T>, run: (body: T, from: Caller | null) => Promise<unknown>) =>
    route("POST", "/" + name, async (c) => {
      const body = schema.safeParse(await c.req.json().catch(() => null));
      if (!body.success) return c.json({ error: "Invalid request: " + name }, 400);
      try {
        return c.json((await run(body.data, caller(c))) ?? { ok: true });
      } catch (error) {
        bb.log.warn(`${name} failed: ${error instanceof Error ? error.message : String(error)}`);
        return c.json({ error: why(error, "bb could not do this") }, 409);
      }
    });

  // `order`: what the last answer had, as long as the list is on screen.
  post("state", z.strictObject({ order: z.array(z.string().max(300)).max(20_000).nullable() }), async ({ order }, from) => ({
    ...state.snapshot(news.revision, services.settings(), services.speech, services.usage.limits, services.updates.update, order),
    here: !from,
  }));
  route("GET", "/events", (c) => news.listen(c.req.raw.signal));
  route("GET", "/chat", async (c) => {
    const threadId = id.safeParse(c.req.query("id"));
    if (!threadId.success) return c.json({ error: "id required" }, 400);
    try {
      return c.json(await state.chat(threadId.data));
    } catch (error) {
      return c.json({ error: why(error, "The chat is unavailable") }, 409);
    }
  });

  const outcomes = new Outcomes(bb, () => {
    const { showChanges, showPullRequest } = services.settings();
    return { changes: showChanges, pull: showPullRequest };
  });
  route("GET", "/results", async (c) => {
    const query = resultsQuery.safeParse(c.req.query());
    if (!query.success) return c.json({ error: "Invalid request: results" }, 400);
    try {
      return c.json(await outcomes.read(query.data.id, query.data.fresh !== undefined));
    } catch (error) {
      return c.json({ error: why(error, "Git did not answer") }, 409);
    }
  });
  post("pull", pullAction, (action) => outcomes.act(action));

  // What came before the messages the island has.
  route("GET", "/history", async (c) => {
    const [threadId, before] = [id.safeParse(c.req.query("id")), pageBefore.safeParse(c.req.query())];
    if (!threadId.success || !before.success) return c.json({ error: "Invalid request: history" }, 400);
    try {
      return c.json(await state.history(threadId.data, before.data));
    } catch (error) {
      return c.json({ error: why(error, "The history is unavailable") }, 409);
    }
  });

  route("GET", "/step", async (c) => {
    const [threadId, more] = [id.safeParse(c.req.query("threadId")), z.string().min(1).max(2000).safeParse(c.req.query("more"))];
    if (!threadId.success || !more.success) return c.json({ error: "Invalid request: step" }, 400);
    try {
      const step = await readStep(bb, threadId.data, more.data);
      await state.nameThreads([step, ...step.items]);
      return c.json(step);
    } catch (error) {
      return c.json({ error: why(error, "The step is unavailable") }, 409);
    }
  });

  const media = (path: string, answer: (query: z.infer<typeof mediaQuery>, c: Asked) => Promise<Response>) =>
    route("GET", path, async (c) => {
      const query = mediaQuery.safeParse(c.req.query());
      if (!query.success) return c.json({ error: "Invalid request" }, 400);
      try {
        return await answer(query.data, c);
      } catch (error) {
        return c.json({ error: why(error, "The file is unavailable") }, 404);
      }
    });
  media("/image", async (query) => {
    const { bytes, mimeType } = await readImage(bb, query, services.seenElsewhere);
    return new Response(new Uint8Array(bytes), { headers: { "content-type": mimeType } });
  });
  media("/page", async (query, c) => c.json(await readPage(bb, query, caller(c))));

  // What a link leads to that is no web page.
  route("GET", "/file", async (c) => {
    const query = fileQuery.safeParse(c.req.query());
    if (!query.success) return c.json({ error: "Invalid request: file" }, 400);
    try {
      return c.json(await readFile(bb, query.data, caller(c)?.mac));
    } catch (error) {
      return c.json({ error: why(error, "The file is unavailable") }, 404);
    }
  });
  // One that another app has to open, and that is not on the Mac of the app.
  route("GET", "/bytes", async (c) => {
    const query = placeQuery.safeParse(c.req.query());
    if (!query.success) return c.json({ error: "Invalid request: bytes" }, 400);
    try {
      return new Response(new Uint8Array(await readBytes(bb, query.data)), { headers: { "content-type": "application/octet-stream" } });
    } catch (error) {
      return c.json({ error: why(error, "The file is unavailable") }, 404);
    }
  });

  const upload = z.strictObject({ projectId: id, name: z.string().trim().min(1).max(255).regex(/^[^/]+$/) });
  route("POST", "/attach", async (c) => {
    const query = upload.safeParse(c.req.query());
    if (!query.success) return c.json({ error: "Invalid request: attach" }, 400);
    try {
      const { projectId, name } = query.data;
      return c.json(await attach(bb, projectId, name, c.req.header("content-type") ?? "", new Uint8Array(await c.req.arrayBuffer())));
    } catch (error) {
      return c.json({ error: why(error, "Could not attach the file") }, 409);
    }
  });

  // AAC at 32 kbit/s. The helper splits a long dictation well before this.
  const SECOND = 4_000;
  const LONGEST = 300;
  route("POST", "/transcribe", async (c) => {
    const type = c.req.header("content-type");
    const sound = type === "audio/mp4" ? await c.req.arrayBuffer() : null;
    if (!sound?.byteLength || sound.byteLength > SECOND * LONGEST) return c.json({ error: "Invalid request: transcribe" }, 400);
    try {
      return c.json({ text: await services.speech.transcribe(sound, sound.byteLength / SECOND, c.req.raw.signal) });
    } catch (error) {
      return c.json({ error: why(error, "The speech could not be read") }, 409);
    }
  });

  const threads = () => bb.sdk.threads;
  post("warm", z.strictObject({}), async () => {
    void services.router.warm();
    void state.choices.refreshLast();
    void state.choices.refreshGeneral();
    void state.refreshAutomations();
    // The voice service may have been switched in bb since the window was last open.
    const before = services.speech.service;
    if ((await services.speech.refresh()) !== before) news.bump();
  });
  const inside = z.strictObject({ providerId: id, model: id, effort: id.nullable() });
  const shown = z.array(id).max(20);
  post(
    "route",
    z.strictObject({ text: heard, inside: inside.optional(), asked: z.strictObject({ name: heard, shown }).optional() }),
    ({ text, inside, asked }) => readWords(services.router, text, inside, asked),
  );
  post(
    "find",
    z.strictObject({
      text: heard,
      threadWords: heard.nullable(),
      projectId: id.nullable(),
      shown: shown.default([]),
    }),
    ({ text, shown, ...wanted }) => findThreads(services.router, text, wanted, shown),
  );
  // What a “/” and an “@” offer while a message is being written.
  post("commands", commandsQuery, async (where) => ({ commands: await findCommands(bb.sdk, where, state.known) }));
  post("paths", pathsQuery, async (where) => ({ paths: await findPaths(bb.sdk, where, state.known) }));
  // A new one in the folder for projects, or one made of a folder that is there already.
  post("project", z.union([z.strictObject({ name: projectName }), z.strictObject({ path: z.string().trim().regex(/^(~|\/)/).max(4000) })]), async (wanted) => {
    const created = "path" in wanted ? await addFolder(bb, wanted.path) : await createProject(bb, wanted.name, folderOf(services.settings().projectsFolder));
    await state.reload();
    // The model has to learn the new name before it is said.
    void services.router.warm();
    return created;
  });
  post("create", createBody, (body) => createThread(bb, state, body));
  // bb changes what a thread may do and how fast it is together with a message, and only then. `other`: it goes the way Enter does not send it.
  post("send", z.strictObject({ threadId: id, permissionMode, serviceTier, other: z.boolean().default(false), ...message }).refine(notEmpty), async ({ threadId, permissionMode, serviceTier, other, ...body }) => {
    const [thread, steers] = await Promise.all([threads().get({ threadId }), state.choices.refreshGeneral()]);
    await threads().send({
      threadId,
      mode: modeOf(thread.runtime.displayStatus, steers, other),
      input: input(state, body),
      ...(permissionMode ? { permissionMode } : {}),
      ...(serviceTier ? { serviceTier } : {}),
    });
    await state.nameSide(threadId, body.text).catch(() => {});
  });
  post("queue", queueAction, (action) => onQueue(bb.sdk, action, (text) => state.tags(text)));
  post("edit", z.strictObject({ threadId: id, seq: z.number().int().nonnegative(), permissionMode, serviceTier, ...message }).refine(notEmpty), async (edit) => {
    await editMessage(bb, edit, state.tags(edit.text));
    state.schedule(0);
  });
  post("side", target, async ({ threadId }) => await state.openSide(threadId));
  // Closed in the window. It goes only if it was never used.
  post("drop", target, async ({ threadId }) => await state.dropSide(threadId));
  // From the next turn on. The provider of a thread cannot change.
  post("switch", z.strictObject({ threadId: id, model: id, reasoningLevel: id.optional() }), async (change) => {
    await threads().update(change);
  });
  post("open", z.strictObject({ threadId: id.optional(), path: z.string().startsWith("/").max(4000).optional(), automation: z.strictObject({ id, projectId: id }).nullish() }), (what, from) => openInBB(bb, what, !!from));
  post("link", target, async ({ threadId }, from) => ({ url: await linkTo(bb, threadId, !!from) }));
  post("stop", target, async ({ threadId }) => {
    await stopAgent(bb.sdk, threadId);
  });
  // Only this one task. The agent and whatever else goes on in the thread stay as they are.
  post("halt", z.strictObject({ threadId: id, itemId: id }), async (task) => {
    await threads().experimental_backgroundTasks.stop(task);
    state.schedule();
  });
  post("read", target, async ({ threadId }) => {
    await threads().markRead({ threadId });
    state.schedule();
  });
  // bb tells nobody about these two.
  post("unread", target, async ({ threadId }) => {
    await threads().markUnread({ threadId });
    state.schedule(0);
  });
  // The threads below it go along. bb names them all, so that all of them can come back.
  post("archive", target, async ({ threadId }) => {
    const { archivedThreadIds } = await threads().archive({ threadId });
    state.schedule(0);
    return { threadIds: archivedThreadIds };
  });
  post("unarchive", z.strictObject({ threadIds: z.array(id).min(1) }), async ({ threadIds }) => {
    for (const threadId of threadIds.reverse()) await threads().unarchive({ threadId });
    state.schedule(0);
  });
  post("rename", z.strictObject({ threadId: id, title: z.string().trim().min(1).max(1000) }), async (change) => {
    await threads().update(change);
    state.schedule(0);
  });
  // bb reads the thread for that, and takes its time.
  post("title", target, async ({ threadId }) => {
    const { title } = await threads().experimental_regenerateTitle({ threadId });
    state.schedule(0);
    return { title };
  });
  post("pin", z.strictObject({ threadId: id, pinned: z.boolean() }), async ({ threadId, pinned }) => {
    await (pinned ? threads().pin({ threadId }) : threads().unpin({ threadId }));
    state.schedule(0);
  });
  // How many more would go along, for the question before it.
  post("cascade", target, async ({ threadId }) => {
    const { threads: [all] } = await threads().experimental_listCascade({ threadIds: [threadId], action: "delete" });
    return { count: all?.cascadeThreadIds.filter((one) => one !== threadId).length ?? 0 };
  });
  post("delete", target, async ({ threadId }) => {
    await threads().delete({ threadId, childThreadsConfirmed: true });
    state.schedule(0);
  });
  post("answer", z.strictObject({ threadId: id, askId: id, answer }), async ({ threadId, askId, answer }) => {
    await answerAsk(bb, threadId, askId, answer);
    state.schedule();
  });
  post("settings", settingsPatch, async (change) => {
    await services.save(change);
  });
  // For the next new threads with this provider.
  post("speed", z.strictObject({ providerId: id, tier: id }), async ({ providerId, tier }) => {
    await state.chosen.choose(providerId, tier);
    news.bump();
  });
  post("update", z.strictObject({}), () => services.updates.start());
  post("off", z.strictObject({}), (_, from) => services.turnOff(from?.mac ?? null));
}
