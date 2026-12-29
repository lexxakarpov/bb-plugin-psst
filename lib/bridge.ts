import { randomBytes, randomUUID, timingSafeEqual } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import type { AddressInfo } from "node:net";
import type { z } from "zod";
import { cut, type farSignals, Pieces } from "./far-contract.ts";
import type { HelperCommand } from "./revisions.ts";

type Ask = z.infer<(typeof farSignals)["ask"]["payload"]>;
type Answer = { id: string; at: number; of: number; body: string; status: number; type: string };

/** More than bb takes for a file with a message. */
const LARGEST = 40 * 1024 * 1024;
const BEAT = 15_000;

const same = (a: string, b: string) => a.length === b.length && timingSafeEqual(Buffer.from(a), Buffer.from(b));

/**
 * What Psst.app talks to on a Mac that the server is not on. It has the same routes as the plugin (http.ts), and hands
 * every request on. Only news are kept here: the app waits for them on one long answer.
 */
export class Bridge {
  readonly token = randomBytes(32).toString("base64url");
  /** Pages cannot send a token, so their address is the secret. */
  private readonly key = randomBytes(24).toString("base64url");
  private server?: Server;
  private readonly waiting = new Map<string, { response: ServerResponse; pieces: Pieces }>();
  private readonly apps = new Set<ServerResponse>();
  private revision = 0;
  private reachable = false;
  private readonly ask: (ask: Ask) => void;
  private readonly drop: (id: string) => void;

  constructor(ask: (ask: Ask) => void, drop: (id: string) => void) {
    this.ask = ask;
    this.drop = drop;
  }

  get endpoint() {
    return `http://127.0.0.1:${(this.server!.address() as AddressInfo).port}`;
  }
  get pages() {
    return `${this.endpoint}/pages/${this.key}`;
  }

  async open() {
    if (this.server) return;
    const server = createServer((request, response) => {
      void this.serve(request, response).catch(() => response.destroy());
    });
    await new Promise<void>((done, fail) => server.once("error", fail).listen(0, "127.0.0.1", done));
    this.server = server;
    setInterval(() => this.apps.forEach((app) => app.write(": beat\n\n")), BEAT).unref();
  }
  close() {
    this.away();
    this.server?.close();
    this.server?.closeAllConnections();
  }

  /** The server is there, and this is the state of things. */
  here(revision: number) {
    this.reachable = true;
    if (revision !== this.revision) this.say({ revision: (this.revision = revision) });
  }
  /** Nobody can answer now. The app sees it by the end of its long answer, and asks for a new one until it gets it. */
  away() {
    this.reachable = false;
    for (const app of this.apps) app.end();
    for (const { response } of this.waiting.values()) fail(response, 503, "bb is out of reach");
    this.waiting.clear();
  }
  command(command: HelperCommand) {
    this.say({ command });
    return this.apps.size > 0;
  }
  private say(message: { revision: number } | { command: HelperCommand }) {
    for (const app of this.apps) app.write(`data: ${JSON.stringify(message)}\n\n`);
  }

  answer({ id, status, type, ...piece }: Answer) {
    const asked = this.waiting.get(id);
    const body = asked?.pieces.add(piece);
    if (!asked || !body) return;
    this.waiting.delete(id);
    asked.response.writeHead(status, { "content-type": type, "content-length": body.byteLength, "cache-control": "no-store" }).end(body);
  }

  private async serve(request: IncomingMessage, response: ServerResponse) {
    // A page on the web may get here under a name of its own, but not under this one.
    if (request.headers.host !== new URL(this.endpoint).host) return fail(response, 403, "Local client required");
    const url = request.url ?? "/";
    const [, key = "", file = ""] = /^\/pages\/([^/]+)(\/.*)$/.exec(url) ?? [];
    const page = same(key, this.key);
    if (!page && !same(String(request.headers["x-bb-plugin-token"] ?? ""), this.token)) return fail(response, 403, "Local authenticated client required");
    const { method } = request;
    if (method !== "GET" && (method !== "POST" || page)) return fail(response, 405, "GET or POST");
    if (!this.reachable) return fail(response, 503, "bb is out of reach");

    if (url === "/events") {
      this.apps.add(response);
      response.on("close", () => this.apps.delete(response));
      response.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-store" });
      return void response.write(`data: ${JSON.stringify({ revision: this.revision })}\n\n`);
    }

    const chunks: Buffer[] = [];
    let size = 0;
    for await (const chunk of request as AsyncIterable<Buffer>) {
      if ((size += chunk.byteLength) > LARGEST) return fail(response, 413, "It is too large");
      chunks.push(chunk);
    }
    const id = randomUUID();
    this.waiting.set(id, { response, pieces: new Pieces() });
    response.on("close", () => {
      if (this.waiting.delete(id)) this.drop(id);
    });
    const parts = cut(Buffer.concat(chunks));
    parts.forEach((body, at) => this.ask({ id, at, of: parts.length, body, method, url: page ? file : url, type: request.headers["content-type"] ?? null, page }));
  }
}

function fail(response: ServerResponse, status: number, error: string) {
  if (response.headersSent) return void response.end();
  response.writeHead(status, { "content-type": "application/json" }).end(JSON.stringify({ error }));
}
