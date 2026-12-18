#!/usr/bin/env node
// Smoke-tests the compiled docs engine (docs/engine/mooncrdt.js) in Node.
import { pathToFileURL } from "node:url";
import path from "node:path";
import process from "node:process";

const enginePath = path.resolve("docs/engine/mooncrdt.js");
const url = pathToFileURL(enginePath).href;

function assert(condition, message) {
  if (!condition) {
    throw new Error(message);
  }
}

async function main() {
  const module = await import(url);
  assert(typeof module.mooncrdtRun === "function", "mooncrdtRun export is missing");
  const run = (command) => {
    const out = JSON.parse(module.mooncrdtRun(command));
    assert(!out.error, `command failed: ${command} -> ${out.error || "unknown error"}`);
    return out;
  };

  // Counter converges after offline edits.
  run("reset|counter");
  run("act|counter|a|inc|3");
  run("act|counter|b|dec|2");
  const counter = run("sync|counter|reverse");
  assert(counter.converged && counter.a.value === "1" && counter.b.value === "1", "counter did not converge to 1");
  assert(counter.a.positive === "3" && counter.a.negative === "2", "counter slot totals missing");
  assert(counter.a.posSlots && counter.a.posSlots.a === "3", "counter positive slot map missing");
  assert(counter.b.negSlots && counter.b.negSlots.b === "2", "counter negative slot map missing");

  // Register picks the newer logical write.
  run("reset|register");
  run("act|register|a|set|alpha");
  run("act|register|b|set|beta");
  const register = run("sync|register|ordered");
  assert(register.converged && register.a.value === "beta" && register.b.value === "beta", "register did not converge");

  // Observed-remove set keeps a concurrent add.
  run("reset|orset");
  run("act|orset|a|add|x");
  run("act|orset|a|remove|x");
  run("act|orset|b|add|x");
  const orset = run("sync|orset|ordered");
  assert(orset.converged && orset.a.elements.includes("x") && orset.b.elements.includes("x"), "orset did not converge");
  assert(orset.a.liveTags === "1" && orset.a.tombstones === "1", "orset tag and tombstone telemetry missing");

  // Document sync exposes real LEB128 bytes and converges in both orders.
  let docBytes = 0;
  for (const mode of ["ordered", "reverse"]) {
  run("reset|doc");
  run("act|doc|a|put-text|title=lattice");
  run("act|doc|b|put-int|count=7");
  const doc = run(`sync|doc|${mode}`);
  assert(doc.converged, `doc did not converge in ${mode} mode`);
  assert(doc.sync && doc.sync.wire === "delta-bytes", "doc sync must report delta bytes");
  assert(doc.sync.a2bBytes > 0 && doc.sync.b2aBytes > 0, "doc sync must report non-zero byte counts");
  assert(/^[0-9a-f]+$/.test(doc.sync.a2bHex), "doc sync must report lowercase hex bytes");
  const keys = doc.a.fields.map((field) => field.key);
  assert(keys.includes("title") && keys.includes("count"), "doc fields missing after sync");
  assert(doc.a.fields.length === 2 && doc.b.fields.length === 2, "doc replicas differ after sync");
  assert(doc.a.ops === "2" && doc.b.ops === "2", "doc operation counters missing");
  docBytes = doc.sync.a2bBytes;
  }

  // Text deltas converge even when concurrent edits are applied in reverse order.
  run("reset|text");
  run("act|text|a|insert|Hi");
  run("act|text|b|insert|!?");
  const text = run("sync|text|reverse");
  assert(text.converged, "text did not converge");
  assert(text.a.text === text.b.text && text.a.text.length === 4, "text value is not merged");
  assert(text.vectorA.length === 2 && text.vectorB.length === 2, "text state vectors are incomplete");
  assert(text.a.visible === "4" && text.a.items === "4" && text.a.deleted === "0", "text item telemetry missing");

  console.log(`engine smoke OK: counter=${counter.a.value}, doc=${docBytes}B, text=${JSON.stringify(text.a.text)}`);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
