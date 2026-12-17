const CHANNELS = {
  counter: {
    desc: "Two positive-negative counters. Increment or decrement either replica locally, then join; slots merge by maximum per replica.",
    name: "counter"
  },
  register: {
    desc: "Two last-writer-wins registers ordered by hybrid logical clock. Write on both sides while the link is cut, then join to keep the strictly newer write.",
    name: "register"
  },
  orset: {
    desc: "Two observed-remove sets. Add or remove tokens on either side; a concurrent add with a fresh tag survives a removal of an older tag.",
    name: "orset"
  },
  doc: {
    desc: "Two document replicas with scalar fields. Each sync computes state-vector deltas, encodes them as LEB128 bytes, and decodes them on the other side.",
    name: "doc"
  },
  text: {
    desc: "Two collaborative text sequences. Append or delete characters offline on both sides; sync transfers causally ordered item deltas and converges to one string.",
    name: "text"
  }
};

const channelRail = document.getElementById("channelRail");
const channelDesc = document.getElementById("channelDesc");
const bodyA = document.getElementById("bodyA");
const bodyB = document.getElementById("bodyB");
const labStatus = document.getElementById("labStatus");
const syncNote = document.getElementById("syncNote");
const syncBtn = document.getElementById("syncBtn");
const linkBtn = document.getElementById("linkBtn");
const resetBtn = document.getElementById("resetBtn");
const reverseOrder = document.getElementById("reverseOrder");
const vecA = document.getElementById("vecA");
const vecB = document.getElementById("vecB");
const convergeText = document.getElementById("convergeText");
const wireBox = document.getElementById("wireBox");
const engineWarn = document.getElementById("engineWarn");

let runCommand = null;
let channel = "counter";
let offline = false;

function controlsFor(which, side) {
  if (which === "counter") {
    return `
      <div class="state-display"><span class="big" data-val>0</span><span class="meta" data-meta>value</span></div>
      <div class="action-row">
        <button class="btn small" type="button" data-act="inc" data-arg="1">+1</button>
        <button class="btn small ghost" type="button" data-act="inc" data-arg="3">+3</button>
        <button class="btn small ghost" type="button" data-act="dec" data-arg="1">-1</button>
      </div>`;
  }
  if (which === "register") {
    return `
      <div class="state-display"><span class="big" data-val>draft</span><span class="meta" data-meta>hlc</span></div>
      <div class="action-row">
        <div class="field"><span>New value</span><input class="input" data-input="value" type="text" value="draft" autocomplete="off"></div>
        <button class="btn small" type="button" data-act="set">Write</button>
      </div>`;
  }
  if (which === "orset") {
    return `
      <div class="state-display"><div class="chip-row" data-chips></div><span class="meta" data-meta>live elements</span></div>
      <div class="action-row">
        <div class="field"><span>Item</span><input class="input" data-input="item" type="text" value="x" autocomplete="off"></div>
        <button class="btn small" type="button" data-act="add">Add</button>
        <button class="btn small ghost" type="button" data-act="remove">Remove</button>
      </div>`;
  }
  if (which === "doc") {
    return `
      <div class="state-display doc-fields" data-fields></div>
      <div class="action-row">
        <div class="field"><span>Key</span><input class="input" data-input="key" type="text" value="title" autocomplete="off"></div>
        <div class="field"><span>Kind</span><span class="select-wrap"><select class="select" data-input="kind"><option value="put-text">text</option><option value="put-int">int</option><option value="put-bool">bool</option><option value="put-null">null</option></select></span></div>
        <div class="field"><span>Value</span><input class="input" data-input="value" type="text" value="lattice" autocomplete="off"></div>
        <button class="btn small" type="button" data-act="put">Put</button>
        <button class="btn small ghost" type="button" data-act="delete">Delete</button>
      </div>`;
  }
  return `
    <div class="text-stage" data-text></div>
    <div class="action-row">
      <div class="field"><span>Append chars</span><input class="input" data-input="text" type="text" value="hello" autocomplete="off"></div>
      <button class="btn small" type="button" data-act="insert">Append</button>
      <button class="btn small ghost" type="button" data-act="delete">Delete last</button>
    </div>`;
}

function setStatus(ok, text) {
  if (!labStatus) {
    return;
  }
  labStatus.classList.toggle("ok", ok);
  labStatus.classList.toggle("diverged", !ok);
  const label = labStatus.querySelector("span");
  if (label) {
    label.textContent = text;
  }
}

function readInput(side, name) {
  const body = side === "a" ? bodyA : bodyB;
  const el = body.querySelector('[data-input="' + name + '"]');
  return el ? el.value : "";
}

function commandFor(side, act, button) {
  const cmdSide = side === "a" ? "a" : "b";
  if (channel === "counter") {
    const arg = button && button.getAttribute("data-arg") ? button.getAttribute("data-arg") : "1";
    return "act|counter|" + cmdSide + "|" + act + "|" + arg;
  }
  if (channel === "register") {
    const value = readInput(side, "value").trim() || "empty";
    return "act|register|" + cmdSide + "|set|" + value;
  }
  if (channel === "orset") {
    const item = readInput(side, "item").trim() || "x";
    return "act|orset|" + cmdSide + "|" + act + "|" + item;
  }
  if (channel === "doc") {
    const key = readInput(side, "key").trim() || "field";
    if (act === "delete") {
      return "act|doc|" + cmdSide + "|delete|" + key + "=";
    }
    const kind = readInput(side, "kind") || "put-text";
    const value = kind === "put-null" ? "" : readInput(side, "value");
    return "act|doc|" + cmdSide + "|" + kind + "|" + key + "=" + value;
  }
  if (channel === "text") {
    if (act === "delete") {
      return "act|text|" + cmdSide + "|delete|";
    }
    return "act|text|" + cmdSide + "|insert|" + readInput(side, "text");
  }
  return "";
}

function buildChannel() {
  if (!bodyA || !bodyB) {
    return;
  }
  bodyA.innerHTML = controlsFor(channel, "a");
  bodyB.innerHTML = controlsFor(channel, "b");
  const bodies = [["a", bodyA], ["b", bodyB]];
  bodies.forEach(function (pair) {
    const side = pair[0];
    const body = pair[1];
    const buttons = body.querySelectorAll("[data-act]");
    for (let i = 0; i < buttons.length; i += 1) {
      buttons[i].addEventListener("click", function (event) {
        const button = event.currentTarget;
        const act = button.getAttribute("data-act");
        try {
          const snap = JSON.parse(runCommand(commandFor(side, act, button)));
          if (snap.error) {
            throw new Error(snap.error);
          }
          render(snap);
          if (syncNote) {
            syncNote.textContent = "local edit on replica " + side.toUpperCase() + " — not yet exchanged";
          }
        } catch (error) {
          if (syncNote) {
            syncNote.textContent = "action failed: " + String(error);
          }
        }
      });
    }
  });
}

function renderSide(side, snap) {
  const data = snap[side];
  const body = side === "a" ? bodyA : bodyB;
  if (!data) {
    return;
  }
  if (channel === "counter") {
    const val = body.querySelector("[data-val]");
    if (val) {
      val.textContent = data.value;
    }
    const meta = body.querySelector("[data-meta]");
    if (meta) {
      meta.textContent = "positive slots minus negative slots";
    }
  } else if (channel === "register") {
    const val = body.querySelector("[data-val]");
    if (val) {
      val.textContent = data.value;
    }
    const meta = body.querySelector("[data-meta]");
    if (meta) {
      meta.textContent = "hlc " + data.hlc;
    }
  } else if (channel === "orset") {
    const chips = body.querySelector("[data-chips]");
    const meta = body.querySelector("[data-meta]");
    if (meta) {
      meta.textContent = data.elements.length + " live element" + (data.elements.length === 1 ? "" : "s");
    }
    if (chips) {
      while (chips.firstChild) {
        chips.removeChild(chips.firstChild);
      }
      if (data.elements.length === 0) {
        const empty = document.createElement("span");
        empty.className = "mono";
        empty.style.color = "var(--muted)";
        empty.style.fontSize = "0.68rem";
        empty.textContent = "empty set";
        chips.appendChild(empty);
      } else {
        data.elements.forEach(function (item) {
          const chip = document.createElement("span");
          chip.className = "chip";
          chip.textContent = item;
          chips.appendChild(chip);
        });
      }
    }
  } else if (channel === "doc") {
    const fields = body.querySelector("[data-fields]");
    if (fields) {
      while (fields.firstChild) {
        fields.removeChild(fields.firstChild);
      }
      if (data.fields.length === 0) {
        const empty = document.createElement("span");
        empty.className = "mono";
        empty.style.color = "var(--muted)";
        empty.style.fontSize = "0.7rem";
        empty.textContent = "no fields";
        fields.appendChild(empty);
      } else {
        data.fields.forEach(function (field) {
          const row = document.createElement("div");
          row.className = "doc-field";
          const k = document.createElement("span");
          k.textContent = field.key;
          const kind = document.createElement("span");
          kind.textContent = field.kind;
          const value = document.createElement("span");
          value.textContent = field.kind === "null" ? "null" : field.value;
          row.appendChild(k);
          row.appendChild(kind);
          row.appendChild(value);
          fields.appendChild(row);
        });
      }
    }
  } else if (channel === "text") {
    const stage = body.querySelector("[data-text]");
    if (stage) {
      stage.textContent = data.text || "";
    }
  }
}

function formatVector(snap, key) {
  const vec = snap[key];
  if (!vec || vec.length === 0) {
    return channel === "doc" || channel === "text" ? "(empty)" : "— state join (no vector)";
  }
  return vec.map(function (pair) {
    return pair[0] + ":" + pair[1];
  }).join("  ");
}

function renderWire(sync) {
  if (!wireBox) {
    return;
  }
  if (!sync) {
    wireBox.textContent = "No sync yet — edit either replica, then sync.";
    return;
  }
  const lines = [];
  if (sync.wire === "delta-bytes") {
    lines.push("doc delta · order: " + sync.mode);
    lines.push("A -> B  " + sync.a2bBytes + " bytes · " + sync.a2bItems + " ops");
    lines.push(sync.a2bHex || "(empty delta)");
    lines.push("B -> A  " + sync.b2aBytes + " bytes · " + sync.b2aItems + " ops");
    lines.push(sync.b2aHex || "(empty delta)");
  } else if (sync.wire === "item-delta") {
    lines.push("text delta · order: " + sync.mode);
    lines.push("A -> B  " + sync.a2bItems + " items");
    lines.push("B -> A  " + sync.b2aItems + " items");
  } else {
    lines.push("full-state join · " + sync.wire + " · order: " + sync.mode);
    lines.push("Both replicas merged every local state; counters take per-replica maxima, registers keep the newer clock, sets join live tags and tombstones.");
  }
  wireBox.textContent = lines.join("\n");
}

function render(snap) {
  if (!snap || snap.error) {
    return;
  }
  renderSide("a", snap);
  renderSide("b", snap);
  if (vecA) {
    vecA.textContent = formatVector(snap, "vectorA");
  }
  if (vecB) {
    vecB.textContent = formatVector(snap, "vectorB");
  }
  if (convergeText) {
    convergeText.textContent = snap.converged ? "converged — identical visible state" : "diverged — two local views";
  }
  if (snap.converged) {
    setStatus(true, snap.sync ? "lattice locked" : "mirrors match");
  } else {
    setStatus(false, "views diverged");
  }
  renderWire(snap.sync);
}

function updateLinkControls() {
  if (syncBtn) {
    syncBtn.disabled = offline;
  }
  if (linkBtn) {
    linkBtn.textContent = offline ? "Reconnect & sync" : "Cut link";
  }
}

function doSync(fromReconnect) {
  if (!runCommand) {
    return;
  }
  const mode = reverseOrder && reverseOrder.checked ? "reverse" : "ordered";
  try {
    const snap = JSON.parse(runCommand("sync|" + channel + "|" + mode));
    if (snap.error) {
      throw new Error(snap.error);
    }
    offline = false;
    updateLinkControls();
    render(snap);
    if (syncNote) {
      syncNote.textContent = fromReconnect
        ? "reconnected — missed deltas exchanged in one state-vector step (" + mode + " order)"
        : "synced in " + mode + " delivery order";
    }
  } catch (error) {
    if (syncNote) {
      syncNote.textContent = "sync failed: " + String(error);
    }
  }
}

function resetChannel() {
  if (!runCommand) {
    return;
  }
  try {
    const snap = JSON.parse(runCommand("reset|" + channel));
    render(snap);
    if (syncNote) {
      syncNote.textContent = "channel reset — edit either replica, then sync";
    }
  } catch (error) {
    if (syncNote) {
      syncNote.textContent = "reset failed: " + String(error);
    }
  }
}

function selectChannel(next) {
  if (!CHANNELS[next]) {
    return;
  }
  channel = next;
  offline = false;
  updateLinkControls();
  const buttons = channelRail ? channelRail.querySelectorAll("[data-channel]") : [];
  for (let i = 0; i < buttons.length; i += 1) {
    buttons[i].setAttribute("aria-selected", buttons[i].getAttribute("data-channel") === channel ? "true" : "false");
  }
  if (channelDesc) {
    channelDesc.textContent = CHANNELS[channel].desc;
  }
  buildChannel();
  resetChannel();
}

function init(run) {
  runCommand = run;
  if (channelRail) {
    channelRail.addEventListener("click", function (event) {
      const button = event.target.closest("[data-channel]");
      if (!button) {
        return;
      }
      selectChannel(button.getAttribute("data-channel"));
    });
    channelRail.addEventListener("keydown", function (event) {
      if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") {
        return;
      }
      const order = ["counter", "register", "orset", "doc", "text"];
      const index = order.indexOf(channel);
      const next = event.key === "ArrowRight" ? (index + 1) % order.length : (index + order.length - 1) % order.length;
      selectChannel(order[next]);
      const target = channelRail.querySelector('[data-channel="' + order[next] + '"]');
      if (target) {
        target.focus();
      }
    });
  }
  if (syncBtn) {
    syncBtn.addEventListener("click", function () {
      doSync(false);
    });
  }
  if (linkBtn) {
    linkBtn.addEventListener("click", function () {
      if (offline) {
        doSync(true);
      } else {
        offline = true;
        updateLinkControls();
        if (syncNote) {
          syncNote.textContent = "link cut — edits stay local until reconnect";
        }
      }
    });
  }
  if (resetBtn) {
    resetBtn.addEventListener("click", function () {
      offline = false;
      updateLinkControls();
      resetChannel();
    });
  }
  selectChannel("counter");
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
    if (engineWarn) {
      engineWarn.classList.add("show");
    }
    setStatus(false, "engine not loaded");
  });
