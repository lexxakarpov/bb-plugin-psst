import assert from "node:assert/strict";
import { test } from "node:test";
import { Tour } from "../lib/tour.ts";

const list = (...rows) => rows.map((row) => ({ id: row.split(" ")[0], status: row.split(" ")[1] ?? "running" }));
/** Walks from thread to thread the way a person with the arrow keys does. */
const walk = (tour, threads, from, steps) => steps.map((by) => (from = tour.step(threads, from, by) ?? from));

test("from the list the first step leads to the most pressing thread, the other way to the last", () => {
  const threads = list("a needs", "b", "c done", "d idle");
  assert.equal(new Tour().step(threads, null, 1), "a");
  assert.equal(new Tour().step(threads, null, -1), "c");
});

test("the round passes every active thread and comes back to its start; backwards is the same way", () => {
  const threads = list("a needs", "b", "c done", "d idle");
  assert.deepEqual(walk(new Tour(), threads, "b", [1, 1, 1, -1, -1, -1]), ["a", "c", "b", "c", "a", "b"]);
});

test("a new order of the list does not turn the walk into a circle of two", () => {
  const tour = new Tour();
  assert.equal(tour.step(list("a", "b", "c"), "a", 1), "b");
  // Whoever has just worked is on top now.
  assert.equal(tour.step(list("b", "a", "c"), "b", 1), "c");
});

test("a thread that was read drops out of the round as soon as it is left", () => {
  const tour = new Tour();
  assert.deepEqual(walk(tour, list("a", "b done", "c"), "a", [1, 1]), ["b", "c"]);
  assert.deepEqual(walk(tour, list("a", "c", "b idle"), "c", [-1, -1, 1, 1]), ["a", "c", "a", "c"]);
});

test("a quiet thread that was opened by hand is no stop, however often the round is walked", () => {
  const threads = list("a", "b", "old idle"), tour = new Tour();
  assert.deepEqual(walk(tour, threads, "old", [1, 1, 1, 1, -1, -1]), ["a", "b", "a", "b", "a", "b"]);
  assert.deepEqual(tour.around(threads, "a"), ["b"]);
});

test("looking around names the neighbours, the nearest first, and takes no step", () => {
  const threads = list("a needs", "b", "c done", "d", "e", "f idle"), tour = new Tour();
  assert.deepEqual(tour.around(threads, "b"), ["a", "e", "c", "d"]);
  assert.deepEqual(tour.around(threads, "b"), ["a", "e", "c", "d"]);
  assert.equal(tour.step(threads, "b", 1), "a");
  assert.deepEqual(tour.around(list("a", "b"), "a"), ["b"]);
  assert.deepEqual(tour.around(list("a"), "a"), []);
});

test("an archived thread is gone at once, and a new one joins the round", () => {
  const tour = new Tour();
  assert.equal(tour.step(list("a", "b", "c"), "a", 1), "b");
  assert.deepEqual(walk(tour, list("d needs", "b", "c"), "b", [1, 1, 1]), ["c", "d", "b"]);
});

test("an idle thread, or one the list does not know, is a place to start from", () => {
  assert.equal(new Tour().step(list("a", "z idle"), "z", 1), "a");
  assert.equal(new Tour().step(list("a", "b"), "child", -1), "b");
});

test("with nowhere to go it says so", () => {
  assert.equal(new Tour().step([], null, 1), null);
  assert.equal(new Tour().step(list("a", "b idle"), "a", 1), null);
  assert.equal(new Tour().step(list("b idle"), "a", -1), null);
});
