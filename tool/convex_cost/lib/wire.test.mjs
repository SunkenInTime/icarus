import assert from "node:assert/strict";
import { test } from "node:test";
import { WireCounter } from "./wire.mjs";

const add = (...queryIds) =>
  JSON.stringify({
    type: "ModifyQuerySet",
    baseVersion: 0,
    newVersion: 1,
    modifications: queryIds.map((queryId) => ({ type: "Add", queryId, udfPath: "page:getElementSlice", args: [{}] })),
  });

const transition = (...modifications) =>
  JSON.stringify({
    type: "Transition",
    startVersion: { querySet: 0, ts: "0", identity: 0 },
    endVersion: { querySet: 1, ts: "1", identity: 0 },
    modifications,
  });

const updated = (queryId) => ({ type: "QueryUpdated", queryId, value: { elements: [] }, logLines: [], journal: null });
const failed = (queryId) => ({ type: "QueryFailed", queryId, errorMessage: "Server Error", logLines: [], journal: null });

const chunksOf = (json, parts) => {
  const size = Math.ceil(json.length / parts);
  return Array.from({ length: parts }, (_, partNumber) =>
    JSON.stringify({
      type: "TransitionChunk",
      chunk: json.slice(partNumber * size, (partNumber + 1) * size),
      partNumber,
      totalParts: parts,
      transitionId: "t1",
    }),
  );
};

test("a query's first answer is not a re-run, whichever transition carries it", () => {
  const counter = new WireCounter();
  const wire = counter.connection();
  wire.sent(add(1));
  wire.received(transition(updated(1)));
  wire.sent(add(2));
  wire.received(transition(updated(1), updated(2)));
  assert.equal(counter.answersAfterTheFirst, 1);
  assert.equal(counter.queriesAwaitingAnAnswer(), 0);
});

test("a first answer that arrives after the next query was added is still a first answer", () => {
  const counter = new WireCounter();
  const wire = counter.connection();
  wire.sent(add(1));
  wire.sent(add(2));
  wire.received(transition(updated(2)));
  wire.received(transition(updated(1)));
  assert.equal(counter.answersAfterTheFirst, 0);
});

test("a later QueryUpdated and a later QueryFailed are re-runs; a first QueryFailed is not", () => {
  const counter = new WireCounter();
  const wire = counter.connection();
  wire.sent(add(1, 2));
  wire.received(transition(updated(1), failed(2)));
  assert.equal(counter.answersAfterTheFirst, 0);
  wire.received(transition(updated(1)));
  wire.received(transition(failed(1)));
  assert.equal(counter.answersAfterTheFirst, 2);
});

test("a transition split into chunks is counted once, when its last chunk arrives", () => {
  const counter = new WireCounter();
  const wire = counter.connection();
  wire.sent(add(1, 2));
  wire.received(transition(updated(1), updated(2)));
  const [first, second, third] = chunksOf(transition(updated(1), updated(2)), 3);
  wire.received(first);
  wire.received(second);
  assert.equal(counter.answersAfterTheFirst, 0);
  wire.received(third);
  assert.equal(counter.answersAfterTheFirst, 2);
});

test("two devices keep their own counts", () => {
  const coach = new WireCounter();
  const teammate = new WireCounter();
  const coachWire = coach.connection();
  const teammateWire = teammate.connection();
  coachWire.sent(add(1));
  teammateWire.sent(add(1));
  coachWire.received(transition(updated(1)));
  teammateWire.received(transition(updated(1)));
  teammateWire.received(transition(updated(1)));
  assert.equal(coach.answersAfterTheFirst, 0);
  assert.equal(teammate.answersAfterTheFirst, 1);
});

test("after a reconnect the same queries are added again, and an answer to one answered before is a re-run", () => {
  const counter = new WireCounter();
  const dropped = counter.connection();
  dropped.sent(add(1));
  dropped.received(transition(updated(1)));
  dropped.received(chunksOf(transition(updated(1)), 2)[0]);
  const fresh = counter.connection();
  fresh.sent(add(1));
  fresh.received(transition(updated(1)));
  assert.equal(counter.queriesAdded.size, 1);
  assert.equal(counter.answersAfterTheFirst, 1);
});

test("answers in a format the counter does not know leave queries awaiting an answer, so the lane can fail", () => {
  const counter = new WireCounter();
  const wire = counter.connection();
  wire.sent(add(1, 2));
  wire.received(JSON.stringify({ type: "Transition", modifications: [{ type: "QueryResult", queryId: 1 }] }));
  wire.received(JSON.stringify({ type: "Update", modifications: [updated(2)] }));
  assert.equal(counter.answersAfterTheFirst, 0);
  assert.equal(counter.queriesAwaitingAnAnswer(), 2);
});

test("a device whose client answered one query from a live subscription it already held reads as healthy", () => {
  const counter = new WireCounter();
  const wire = counter.connection();
  wire.sent(add(1, 2));
  wire.received(transition(updated(1), updated(2)));
  assert.equal(counter.misreadFor(3), null);
});

test("adds the counter cannot read show as answers to queries it never saw added", () => {
  const counter = new WireCounter();
  const wire = counter.connection();
  wire.sent(JSON.stringify({ type: "ModifyQuerySet", modifications: [{ type: "Subscribe", queryId: 1 }] }));
  wire.received(transition(updated(1)));
  assert.match(counter.misreadFor(1), /1 answers to queries it never saw added/);
});

test("answers the counter cannot read leave added queries unanswered", () => {
  const counter = new WireCounter();
  const wire = counter.connection();
  wire.sent(add(1));
  wire.received(JSON.stringify({ type: "Transition", modifications: [{ type: "QueryResult", queryId: 1 }] }));
  assert.match(counter.misreadFor(1), /saw 1 queries added for the 1 asked for, 0 of them answered/);
});

test("a device that asked for queries while the counter saw nothing at all is a misread", () => {
  assert.notEqual(new WireCounter().misreadFor(4), null);
  assert.equal(new WireCounter().misreadFor(0), null);
});
