import type { BbPluginApi } from "@get-bb/plugin-sdk";
import {
  type Catalog,
  type Findable,
  type Inside,
  findMessage,
  parseFound,
  parseRoute,
  type Route,
  routeMessage,
  routePrompt,
} from "./route-prompt.ts";

interface Answer<T> {
  value: T | null;
  /** Display name of the model that answered. */
  by: string | null;
  /** Why there is no answer, in words for the user. */
  reason: string | null;
}
interface Candidate {
  key: string;
  providerId: string;
  model: string;
  name: string;
  /** Reading a sentence takes little thought. Undefined: the model has no such step. */
  effort: "low" | undefined;
  /** Whether it has that step is not known yet. */
  untold: boolean;
  /** The machine that has it. */
  hostId: string | undefined;
}
interface Session {
  threadId: string;
  catalog: string;
  turns: number;
  usedAt: number;
  /** One question at a time, so an answer always belongs to the last question. */
  queue: Promise<unknown>;
  waiter: { resolve: (text: string) => void; reject: (error: Error) => void } | null;
}

const ANSWER_MS = 7_000;
const START_MS = 30_000;
/** How long a model that failed is skipped before it gets another chance. */
const REST_MS = 60_000;
/** Old questions only slow the thread down, so it is replaced while nobody is waiting. */
const TURNS = 40;
const COLD_MS = 4 * 60_000;
/** Every version so far has written it when it started, so macs.ts takes it for the trace of an older one. */
export const THREADS_KEY = "router-threads";

export const parseChain = (source: string) =>
  source
    .split(",")
    .map((part) => part.trim())
    .filter((part) => /^[^/\s]+\/\S+$/.test(part));

const keyOf = ({ providerId, id }: Catalog["models"][number]) => `${providerId}/${id}`;

/**
 * Asks a fast model which project and model a half-finished sentence names.
 *
 * Each model gets one hidden bb thread that stays loaded between questions. Going through bb means the
 * user's own accounts and limits apply and the plugin never sees a key.
 */
export class Router {
  private sessions = new Map<string, Promise<Session>>();
  private waiting = new Map<string, Session>();
  private restUntil = new Map<string, number>();
  private closed = false;
  private readonly bb: BbPluginApi;
  private readonly catalog: () => Catalog;
  private readonly threads: () => Findable[];
  private readonly chain: () => string;
  private readonly personalProject: () => string | null;

  constructor(
    bb: BbPluginApi,
    options: {
      catalog: () => Catalog;
      threads: () => Findable[];
      chain: () => string;
      personalProject: () => string | null;
    },
  ) {
    this.bb = bb;
    this.catalog = options.catalog;
    this.threads = options.threads;
    this.chain = options.chain;
    this.personalProject = options.personalProject;
  }

  listen() {
    this.bb.events.on("thread.idle", ({ thread, lastAssistantText }) => {
      this.waiting.get(thread.id)?.waiter?.resolve(lastAssistantText ?? "");
    });
    this.bb.events.on("thread.failed", ({ thread, error }) => {
      this.waiting.get(thread.id)?.waiter?.reject(new Error(error ?? "the model returned an error"));
    });
    // The labeller has no business asking for permissions: drop the thread instead of answering.
    this.bb.events.on("interaction.pending", ({ thread }) => {
      this.waiting.get(thread.id)?.waiter?.reject(new Error("the model tried to do the task instead of labelling it"));
    });
  }

  /**
   * The models from the settings that bb has. If it has none of them, the default model of each provider takes their
   * place, but only where a model that begins to do the task instead of reading it would have to ask first.
   */
  private candidates(): Candidate[] {
    const { models } = this.catalog();
    const chain = parseChain(this.chain());
    const chosen = chain.flatMap((key) => models.find((model) => keyOf(model) === key) ?? []);
    return (chosen.length || !chain.length ? chosen : models.filter((model) => model.isDefault && model.guarded)).map((model) => ({
      key: keyOf(model),
      providerId: model.providerId,
      model: model.id,
      name: model.name,
      effort: model.efforts.includes("low") ? "low" : undefined,
      untold: model.untold ?? false,
      hostId: model.hosts?.[0],
    }));
  }
  private rested(candidate: Candidate) {
    return (this.restUntil.get(candidate.key) ?? 0) <= Date.now();
  }

  /** Called when the composer opens: by the time a few words are said the model is awake. */
  async warm() {
    const candidate = this.candidates().find((item) => this.rested(item));
    if (!candidate) return;
    try {
      const session = await this.session(candidate, true);
      if (Date.now() - session.usedAt > COLD_MS) await this.ask(session, routeMessage(""), ANSWER_MS * 2);
    } catch (error) {
      this.rest(candidate, error);
    }
  }

  /**
   * Which project, model, threads and command the words name. `inside`: they are said in a thread. `asked`: the threads
   * the person is choosing from right now, in the order they see them.
   */
  route(heard: string, inside?: Inside, asked?: { name: string; shown: string[] }): Promise<Answer<Route>> {
    const threads = this.threads();
    const shown = asked?.shown.map((id) => threads.find((thread) => thread.id === id) ?? { title: "gone", projectName: "" });
    return this.attempt(async (session) =>
      parseRoute(
        await this.ask(session, routeMessage(heard, inside, this.catalog(), asked && { name: asked.name, shown: shown ?? [] }), ANSWER_MS),
        heard,
        this.catalog(),
        !!inside,
      ),
    );
  }

  /**
   * Which threads fit a request to open one, best first. A second question, asked only when a thread is
   * wanted: the list is long and changes all the time. `shown` are the threads the person is choosing from
   * right now, in the order they see them.
   */
  async find(
    heard: string,
    { threadWords, projectId }: Pick<Route, "threadWords" | "projectId">,
    shown: string[] = [],
  ): Promise<Answer<string[]>> {
    const threads = this.threads();
    // "Open the thread in moonlab": no name yet, so offer what is there.
    if (!threadWords) {
      const value = threads.filter((thread) => thread.projectId === projectId).map(({ id }) => id).slice(0, 9);
      return { value, by: null, reason: null };
    }
    return this.attempt(async (session) =>
      parseFound(await this.ask(session, findMessage(threadWords, heard, threads, shown), ANSWER_MS), threads),
    );
  }

  /** Asks the models in turn until one gives a usable answer. */
  private async attempt<T>(question: (session: Session) => Promise<T | null>): Promise<Answer<T>> {
    const none = (reason: string): Answer<T> => ({ value: null, by: null, reason });
    if (!parseChain(this.chain()).length) return none("No model is chosen for this in the settings.");
    const candidates = this.candidates();
    if (!candidates.length) return none("bb has no model that can read your words.");
    let reason = "The models that read your words do not answer.";
    for (const candidate of candidates.filter((item) => this.rested(item))) {
      try {
        const value = await question(await this.session(candidate, false));
        if (!value) throw new Error("the model gave no usable answer");
        return { value, by: candidate.name, reason: null };
      } catch (error) {
        reason = `${candidate.name}: ${this.rest(candidate, error)}`;
      }
    }
    return none(reason);
  }

  private rest(candidate: Candidate, error: unknown) {
    const message = error instanceof Error ? error.message : String(error);
    this.bb.log.warn(`router ${candidate.key}: ${message}`);
    this.restUntil.set(candidate.key, Date.now() + REST_MS);
    this.drop(candidate.key);
    return message.slice(0, 200);
  }

  private async session(candidate: Candidate, idle: boolean): Promise<Session> {
    const wanted = routePrompt(this.catalog());
    const current = this.sessions.get(candidate.key);
    if (current) {
      const session = await current;
      const worn = session.turns >= (idle ? TURNS : TURNS * 2);
      if (session.catalog === wanted && !worn) return session;
      if (this.sessions.get(candidate.key) === current) this.drop(candidate.key);
      return this.session(candidate, idle);
    }
    const created = this.create(candidate, wanted);
    this.sessions.set(candidate.key, created);
    created.catch(() => this.sessions.delete(candidate.key));
    return created;
  }

  /**
   * Agents such as Antigravity tell only the levels of the model they begin with. bb asks for those of another one when it
   * is chosen, keeps them, and leaves out a level it has not heard of: the model would then think for too long.
   */
  private async learn({ hostId, providerId, model }: Candidate): Promise<Candidate["effort"]> {
    const options = await this.bb.sdk.system
      .executionOptions({ hostId, providerId, selectedModel: model, preferCached: true, signal: AbortSignal.timeout(START_MS) })
      .catch(() => null);
    const levels = options?.models.find((one) => one.model === model)?.supportedReasoningEfforts ?? [];
    return levels.some(({ reasoningEffort }) => reasoningEffort === "low") ? "low" : undefined;
  }

  private async create(candidate: Candidate, prompt: string): Promise<Session> {
    const effort = candidate.untold ? await this.learn(candidate) : candidate.effort;
    const projectId = this.personalProject();
    if (!projectId || this.closed) throw new Error("bb is still loading");
    const thread = await this.bb.sdk.threads.spawn({
      projectId,
      environment: { type: "host", hostId: candidate.hostId, workspace: { type: "personal" } },
      providerId: candidate.providerId,
      model: candidate.model,
      ...(effort ? { reasoningLevel: effort } : {}),
      // Its folder is its own and empty; anything beyond editing there needs a permission, which is refused above.
      permissionMode: "accept-edits",
      visibility: "hidden",
      title: "Psst: understanding",
      input: [{ type: "text", text: prompt, mentions: [] }],
    });
    const session: Session = {
      threadId: thread.id,
      catalog: prompt,
      turns: 0,
      usedAt: Date.now(),
      queue: Promise.resolve(),
      waiter: null,
    };
    this.waiting.set(thread.id, session);
    await this.remember();
    try {
      await this.answer(session, START_MS);
      return session;
    } catch (error) {
      void this.discard(session);
      throw error;
    }
  }

  private answer(session: Session, timeout: number): Promise<string> {
    return new Promise<string>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("did not answer in time")), timeout);
      session.waiter = {
        resolve: (text) => (clearTimeout(timer), resolve(text)),
        reject: (error) => (clearTimeout(timer), reject(error)),
      };
    }).finally(() => {
      session.waiter = null;
      session.usedAt = Date.now();
    });
  }

  private ask(session: Session, message: string, timeout: number): Promise<string> {
    const turn = session.queue.then(async () => {
      session.turns++;
      const answer = this.answer(session, timeout);
      const sent = this.bb.sdk.threads.send({
        threadId: session.threadId,
        mode: "auto",
        input: [{ type: "text", text: message, mentions: [] }],
      });
      // A send that fails must fail the question too, without leaving the other promise unhandled.
      return (await Promise.all([answer, sent]))[0];
    });
    session.queue = turn.catch(() => undefined);
    return turn;
  }

  private drop(key: string) {
    const session = this.sessions.get(key);
    this.sessions.delete(key);
    void session?.then((value) => this.discard(value)).catch(() => {});
  }

  private async discard(session: Session) {
    this.waiting.delete(session.threadId);
    await this.erase(session.threadId);
    await this.remember();
  }
  private async erase(threadId: string) {
    const { threads } = this.bb.sdk;
    await threads.stop({ threadId }).catch(() => {});
    await threads.delete({ threadId, childThreadsConfirmed: false }).catch(() => {});
  }
  private remember() {
    return this.bb.storage.kv.set(THREADS_KEY, [...this.waiting.keys()]).catch(() => {});
  }

  /** Removes the hidden threads a previous run left behind. */
  async start() {
    this.closed = false;
    const left = (await this.bb.storage.kv.get<string[]>(THREADS_KEY)) ?? [];
    await Promise.all(left.filter((id) => !this.waiting.has(id)).map((id) => this.erase(id)));
    await this.remember();
  }
  async stop() {
    this.closed = true;
    const threads = [...this.waiting.keys()];
    this.sessions.clear();
    this.waiting.clear();
    await Promise.all(threads.map((id) => this.erase(id)));
    await this.remember();
  }
}
