const statusEl = document.getElementById("homeStatus");
const statusText = statusEl ? statusEl.querySelector("span") : null;
const warnEl = document.getElementById("homeWarn");
const noteEl = document.getElementById("homeNote");
const plateEl = document.querySelector(".hero-plate");
const valA = document.getElementById("homeAVal");
const valB = document.getElementById("homeBVal");
const meterA = document.getElementById("homeMeterA");
const meterB = document.getElementById("homeMeterB");
const deltaA = document.getElementById("homeDeltaA");
const deltaB = document.getElementById("homeDeltaB");
const slotsA = document.getElementById("homeSlotsA");
const slotsB = document.getElementById("homeSlotsB");
const syncBtn = document.getElementById("homeSync");
const sideA = document.querySelector(".console-side.side-a");
const sideB = document.querySelector(".console-side.side-b");

const METER_SCALE = 10;
const timers = {};
let runCommand = null;

function retrigger(el, cls, ms) {
  if (!el) {
    return;
  }
  const key = (el.id || "side") + ":" + cls;
  window.clearTimeout(timers[key]);
  el.classList.remove(cls);
  void el.offsetWidth;
  el.classList.add(cls);
  timers[key] = window.setTimeout(function () {
    el.classList.remove(cls);
  }, ms);
}

function pulsePlate(cls, ms) {
  retrigger(plateEl, cls, ms);
}

function setStatus(ok, text) {
  if (!statusEl || !statusText) {
    return;
  }
  const key = (ok ? "ok" : "diverged") + "|" + text;
  if (statusText.textContent !== text) {
    retrigger(statusEl, "flash", 460);
  }
  statusEl.dataset.state = key;
  statusEl.classList.toggle("ok", ok);
  statusEl.classList.toggle("diverged", !ok);
  statusText.textContent = text;
}

function makeSlot(width, value) {
  const item = document.createElement("span");
  item.className = "slot-bit";
  const tag = document.createElement("em");
  tag.textContent = width;
  const num = document.createElement("i");
  num.textContent = value;
  item.appendChild(tag);
  item.appendChild(num);
  if (Number(value) === 0) {
    item.classList.add("is-zero");
  }
  return item;
}

function renderSlots(el, data) {
  if (!el) {
    return;
  }
  if (!data.posSlots && !data.negSlots) {
    el.textContent = "";
    return;
  }
  const pos = data.posSlots || {};
  const neg = data.negSlots || {};
  const parts = [];
  const posLine = document.createElement("span");
  posLine.className = "slot-line pos";
  posLine.appendChild(Object.assign(document.createElement("b"), { textContent: "+" }));
  posLine.appendChild(makeSlot("a", pos.a || "0"));
  posLine.appendChild(makeSlot("b", pos.b || "0"));
  const negLine = document.createElement("span");
  negLine.className = "slot-line neg";
  negLine.appendChild(Object.assign(document.createElement("b"), { textContent: "-" }));
  negLine.appendChild(makeSlot("a", neg.a || "0"));
  negLine.appendChild(makeSlot("b", neg.b || "0"));
  parts.push(posLine, negLine);
  el.textContent = "";
  parts.forEach(function (part) {
    el.appendChild(part);
  });
}

function renderSide(side, data, value) {
  const valEl = side === "a" ? valA : valB;
  const meterEl = side === "a" ? meterA : meterB;
  const slotsEl = side === "a" ? slotsA : slotsB;
  const sideEl = side === "a" ? sideA : sideB;
  if (valEl) {
    const prev = Number(valEl.textContent);
    valEl.textContent = String(value);
    if (prev !== value) {
      retrigger(valEl, value > prev ? "bump-up" : "bump-down", 380);
    }
  }
  if (meterEl) {
    const fill = Math.min(100, Math.max(0, (Math.abs(value) / METER_SCALE) * 100));
    meterEl.style.setProperty("--fill", fill + "%");
  }
  if (sideEl) {
    sideEl.classList.toggle("is-negative", value < 0);
  }
  if (slotsEl && data) {
    renderSlots(slotsEl, data);
  }
}

function render(snapshot, note) {
  if (!snapshot || snapshot.error) {
    if (noteEl) {
      noteEl.textContent = snapshot && snapshot.error ? snapshot.error : "engine returned no state";
    }
    return;
  }
  const a = Number(snapshot.a.value);
  const b = Number(snapshot.b.value);
  renderSide("a", snapshot.a, a);
  renderSide("b", snapshot.b, b);
  const converged = Boolean(snapshot.converged);
  if (plateEl) {
    plateEl.classList.toggle("is-synced", converged);
    plateEl.classList.toggle("is-diverged", !converged);
    plateEl.dataset.link = converged ? "synced" : "diverged";
  }
  if (converged) {
    setStatus(true, snapshot.sync ? "lattice locked" : "mirrors match");
  } else {
    setStatus(false, "views diverged");
  }
  if (noteEl) {
    if (note) {
      noteEl.textContent = note;
    } else if (converged) {
      noteEl.textContent =
        "Both replicas mirror the same slots at " + a + ". Edit either side, then Join.";
    } else if (a === b) {
      noteEl.textContent =
        "Both values read " + a + ", but each replica still holds its own slots. Join merges them by per-replica maximum.";
    } else {
      noteEl.textContent =
        "Local slots differ. Join takes the maximum for each replica and converges both sides.";
    }
  }
}

function showDelta(side, text, direction) {
  const el = side === "a" ? deltaA : deltaB;
  if (!el) {
    return;
  }
  const key = "delta:" + side;
  window.clearTimeout(timers[key]);
  el.className = "delta-pop";
  void el.offsetWidth;
  el.textContent = text;
  el.classList.add(direction === "down" ? "down" : "up", "show");
  timers[key] = window.setTimeout(function () {
    el.classList.remove("show");
  }, 760);
}

function dispatch(command, options) {
  if (!runCommand) {
    return;
  }
  const opts = options || {};
  try {
    const snapshot = JSON.parse(runCommand(command));
    if (snapshot.error) {
      throw new Error(snapshot.error);
    }
    render(snapshot, opts.note);
    if (opts.kind === "edit") {
      pulsePlate("pulse-" + opts.side, 760);
      retrigger(opts.side === "a" ? sideA : sideB, "is-pulsing", 760);
      showDelta(opts.side, opts.delta, opts.direction);
    } else if (opts.kind === "sync") {
      pulsePlate("pulse-join", 900);
      retrigger(syncBtn, "is-fired", 760);
    } else if (opts.kind === "reset") {
      pulsePlate("pulse-reset", 560);
      showDelta("a", "0", "down");
      showDelta("b", "0", "down");
    }
  } catch (error) {
    if (noteEl) {
      noteEl.textContent = "engine error: " + String(error);
    }
    setStatus(false, "engine error");
  }
}

const ACTIONS = {
  a: { command: "act|counter|a|inc|1", side: "a", delta: "+1", direction: "up" },
  a3: { command: "act|counter|a|inc|3", side: "a", delta: "+3", direction: "up" },
  adec: { command: "act|counter|a|dec|1", side: "a", delta: "-1", direction: "down" },
  b: { command: "act|counter|b|inc|1", side: "b", delta: "+1", direction: "up" },
  b3: { command: "act|counter|b|inc|3", side: "b", delta: "+3", direction: "up" },
  bdec: { command: "act|counter|b|dec|1", side: "b", delta: "-1", direction: "down" }
};

function init(run) {
  runCommand = run;
  const buttons = document.querySelectorAll("[data-home-act]");
  for (let i = 0; i < buttons.length; i += 1) {
    buttons[i].addEventListener("click", function (event) {
      const action = ACTIONS[event.currentTarget.getAttribute("data-home-act")];
      if (action) {
        dispatch(action.command, {
          kind: "edit",
          side: action.side,
          delta: action.delta,
          direction: action.direction
        });
      }
    });
  }
  if (syncBtn) {
    syncBtn.addEventListener("click", function () {
      const wasDiverged = !(plateEl && plateEl.classList.contains("is-synced"));
      dispatch("sync|counter|ordered", {
        kind: "sync",
        note: wasDiverged
          ? "state join — per-replica maxima exchanged; both views hold the same slots"
          : "already joined — merging again is idempotent"
      });
    });
  }
  const reset = document.getElementById("homeReset");
  if (reset) {
    reset.addEventListener("click", function () {
      dispatch("reset|counter", {
        kind: "reset",
        note: "Reset — both replicas start from zero again."
      });
    });
  }
  dispatch("reset|counter", {
    note: "Two replicas, one join. Every value and slot below comes from the compiled library."
  });
}

const engineUrl = new URL("../engine/mooncrdt.js", import.meta.url).href;
import(engineUrl)
  .then(function (module) {
    if (typeof module.mooncrdtRun !== "function") {
      throw new Error("mooncrdtRun export missing");
    }
    init(module.mooncrdtRun);
  })
  .catch(function () {
    if (warnEl) {
      warnEl.style.display = "block";
    }
    setStatus(false, "engine not loaded");
  });
