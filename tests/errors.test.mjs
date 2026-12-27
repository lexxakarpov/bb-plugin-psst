import assert from "node:assert/strict";
import { test } from "node:test";
import { experimental_BbHttpError as BbHttpError } from "@get-bb/plugin-sdk";
import { explain, stopAgent } from "../lib/errors.ts";

const unfinished = () => new BbHttpError({ status: 409, code: "thread_stop_unfinished", message: "Thread thr_a1 is still active; the stop did not finish", body: {} });

test("an error is told in words, with the names of threads", () => {
  const title = (id) => ({ thr_a1: "cdn live" })[id];
  const gone = (id) => new BbHttpError({ status: 404, code: "x", message: `Thread ${id} is archived`, body: {} });
  assert.equal(explain(gone("thr_a1"), "", title), "Thread “cdn live” is archived");
  assert.equal(explain(gone("thr_b2"), "", title), "Thread thr_b2 is archived");
  assert.equal(explain(unfinished(), "", title), "The agent has not stopped. Try again.");
  assert.equal(explain(new Error("No folder"), ""), "No folder");
  assert.equal(explain(null, "It failed"), "It failed");
});

test("a stop has worked if the agent was interrupted, also when the next one is at work already", async () => {
  const stop = (events, error = unfinished()) =>
    stopAgent({ threads: { stop: async () => { throw error; }, events: { list: async () => events() } } }, "thr_a1");
  await stop(() => [{ createdAt: Date.now() + 5 }]);
  await assert.rejects(stop(() => [{ createdAt: Date.now() - 60_000 }]), /did not finish/);
  await assert.rejects(stop(() => []), /did not finish/);
  await assert.rejects(stop(() => { throw new Error("offline"); }), /did not finish/);
  await assert.rejects(stop(() => [{ createdAt: Date.now() + 5 }], new Error("no host")), /no host/);
});
