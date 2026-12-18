const CHANNELS = {
  counter: {
    desc: "Two positive-negative counters. Increment or decrement either replica locally, then join; slots merge by maximum per replica.",
    wireNote: "Per-replica maxima are taken across the positive and negative slots; both replicas end with identical slot maps.",
    name: "counter"
  },
  register: {
    desc: "Two last-writer-wins registers ordered by hybrid logical clock. Write on both sides while the link is cut, then join to keep the strictly newer write.",
    wireNote: "Each side compares the hybrid logical clock on the write; the newer clock wins and both replicas keep that value.",
    name: "register"
  },
  orset: {
    desc: "Two observed-remove sets. Add or remove tokens on either side; a concurrent add with a fresh tag survives a removal of an older tag.",
    wireNote: "Live add tags are joined and tombstones are unioned; tagged adds without a tombstone survive the join.",
    name: "orset"
  },
  doc: {
    desc: "Two document replicas with scalar fields. Each sync computes state-vector deltas, encodes them as LEB128 bytes, and decodes them on the other side.",
    wireNote: "State-vector deltas are encoded to LEB128 bytes, decoded on the peer, and applied per key by hybrid logical clock order.",
    name: "doc"
  },
  text: {
    desc: "Two collaborative text sequences. Append or delete characters offline on both sides; sync transfers causally ordered item deltas and converges to one string.",
    wireNote: "Each side exports the items missing from the peer state vector in causal order; YATA integration converges on one sequence.",
    name: "text"
  }
};

const channelRail = document.getElementById("channelRail");
const channelDesc = document.getElementById("channelDesc");
const bodyA = document.getElementById("bodyA");
const bodyB = document.getElementById("bodyB");
const labGrid = document.querySelector(".lab-grid");
const spine = document.querySelector(".spine");
const labStatus = document.getElementById("labStatus");
const syncNote = document.getElementById("syncNote");
const syncBtn = document.getElementById("syncBtn");
const linkBtn = document.getElementById("linkBtn");
const resetBtn = document.getElementById("resetBtn");
const reverseOrder = document.getElementById("reverseOrder");
const linkLed = document.getElementById("linkLed");
const orderReadout = document.getElementById("orderReadout");
const vecA = document.getElementById("vecA");
const vecB = document.getElementById("vecB");
const convergeText = document.getElementById("convergeText");
const wireBox = document.getElementById("wireBox");
const wireMode = document.getElementById("wireMode");
const engineWarn = document.getElementById("engineWarn");

let runCommand = null;
let channel = "counter";
let offline = false;
let sideState = {
  a: { orset: [], text: "", doc: "" },
  b: { orset: [], text: "", doc: "" }
};

function make(tag, className, text) {
  const node = document.createElement(tag);
  if (className) {
    node.className = className;
  }
  if (text !== undefined) {
    node.textContent = text;
  }
  return node;
}

function clear(node) {
  while (node && node.firstChild) {
    node.removeChild(node.firstChild);
  }
}

function retrigger(node, cls, ms) {
  if (!node) {
    return;
  }
  const timers = node.__mooncrdtTimers || (node.__mooncrdtTimers = {});
  window.clearTimeout(timers[cls]);
  node.classList.remove(cls);
  void node.offsetWidth;
  node.classList.add(cls);
  timers[cls] = window.setTimeout(function () {
    node.classList.remove(cls);
  }, ms);
}

function plateFor(side) {
  const body = side === "a" ? bodyA : bodyB;
  return body ? body.closest(".replica") : null;
}

function controlsFor(which, side) {
  if (which === "counter") {
    return `
      <div class="state-display counter-display">
        <div class="display-top">
          <span class="big" data-val>0</span>
          <span class="display-label">value</span>
        </div>
        <div class="slot-grid">
          <div class="slot-row pos">
            <span class="slot-sign">+</span>
            <span class="slot-total" data-pos>0</span>
            <span class="slot-tags" data-pos-slots></span>
          </div>
          <div class="slot-row neg">
            <span class="slot-sign">-</span>
            <span class="slot-total" data-neg>0</span>
            <span class="slot-tags" data-neg-slots></span>
          </div>
        </div>
      </div>
      <div class="action-row counter-actions">
        <button class="btn small act-btn" type="button" data-act="inc" data-arg="1">+1</button>
        <button class="btn small ghost act-btn" type="button" data-act="inc" data-arg="3">+3</button>
        <button class="btn small ghost act-btn" type="button" data-act="dec" data-arg="1">-1</button>
      </div>`;
  }
  if (which === "register") {
    return `
      <div class="state-display register-display">
        <div class="display-top">
          <span class="big" data-val>draft</span>
          <span class="display-label">value</span>
        </div>
        <div class="clock-line">
          <span class="clock-key">HLC</span>
          <span class="clock-parts" data-meta>wall 0 / logical 0 / a</span>
        </div>
      </div>
      <div class="action-row">
        <div class="field grow"><span>New value</span><input class="input" data-input="value" type="text" value="draft" autocomplete="off" spellcheck="false"></div>
        <button class="btn small act-btn" type="button" data-act="set">Write</button>
      </div>`;
  }
  if (which === "orset") {
    return `
      <div class="state-display orset-display">
        <div class="chip-row" data-chips></div>
        <div class="display-stats" data-meta>0 live elements</div>
      </div>
      <div class="action-row">
        <div class="field grow"><span>Item</span><input class="input" data-input="item" type="text" value="x" autocomplete="off" spellcheck="false"></div>
        <button class="btn small act-btn" type="button" data-act="add">Add</button>
        <button class="btn small ghost act-btn" type="button" data-act="remove">Remove</button>
      </div>`;
  }
  if (which === "doc") {
    return `
      <div class="state-display doc-display">
        <div class="doc-fields" data-fields></div>
        <div class="display-stats" data-meta>0 fields</div>
      </div>
      <div class="action-row doc-actions">
        <div class="field key"><span>Key</span><input class="input" data-input="key" type="text" value="title" autocomplete="off" spellcheck="false"></div>
        <div class="field kind"><span>Kind</span><span class="select-wrap"><select class="select" data-input="kind"><option value="put-text">str</option><option value="put-int">int</option><option value="put-bool">bool</option><option value="put-null">null</option></select></span></div>
        <div class="field grow"><span>Value</span><input class="input" data-input="value" type="text" value="lattice" autocomplete="off" spellcheck="false"></div>
        <button class="btn small act-btn" type="button" data-act="put">Put</button>
        <button class="btn small ghost act-btn" type="button" data-act="delete">Delete</button>
      </div>`;
  }
  return `
    <div class="state-display text-display">
      <div class="text-stage" data-text></div>
      <div class="display-stats" data-meta>0 visible chars</div>
    </div>
    <div class="action-row">
      <div class="field grow"><span>Append characters</span><input class="input" data-input="text" type="text" value="hello" autocomplete="off" spellcheck="false"></div>
      <button class="btn small act-btn" type="button" data-act="insert">Append</button>
      <button class="btn small ghost act-btn" type="button" data-act="delete">Delete last</button>
    </div>`;
}

function setStatus(ok, text) {
  if (!labStatus) {
    return;
  }
  const label = labStatus.querySelector("span");
  if (label && label.textContent !== text) {
    retrigger(labStatus, "flash", 460);
  }
  labStatus.classList.toggle("ok", ok);
  labStatus.classList.toggle("diverged", !ok);
  if (label) {
    label.textContent = text;
  }
}

function readInput(side, name) {
  const body = side === "a" ? bodyA : bodyB;
  const input = body.querySelector('[data-input="' + name + '"]');
  return input ? input.value : "";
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

function markEdited(side) {
  const plate = plateFor(side);
  if (!plate) {
    return;
  }
  plate.classList.add("is-dirty");
  retrigger(plate, "is-edited", 680);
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
          if (!snap.converged) {
            markEdited(side);
          }
          if (syncNote) {
            syncNote.textContent = offline
              ? "link cut — local edit on replica " + side.toUpperCase() + " stays queued until reconnect"
              : "local edit on replica " + side.toUpperCase() + " — held locally until sync";
          }
        } catch (error) {
          if (syncNote) {
            syncNote.textContent = "action failed: " + String(error);
          }
        }
      });
    }
    body.addEventListener("keydown", function (event) {
      if (event.key !== "Enter" || !event.target || !event.target.matches("input, select")) {
        return;
      }
      event.preventDefault();
      const primary = body.querySelector('[data-act="set"], [data-act="add"], [data-act="put"], [data-act="insert"]');
      if (primary) {
        primary.click();
      }
    });
  });
}

function setBigValue(el, text) {
  if (!el) {
    return;
  }
  const prev = el.textContent;
  el.textContent = text;
  if (prev !== text) {
    const a = Number(prev);
    const b = Number(text);
    const cls = !Number.isNaN(a) && !Number.isNaN(b) ? (b > a ? "bump-up" : "bump-down") : "bump-up";
    retrigger(el, cls, 380);
  }
}

function renderSlotTags(el, slots) {
  if (!el) {
    return;
  }
  clear(el);
  if (!slots) {
    return;
  }
  const keys = Object.keys(slots).sort();
  keys.forEach(function (key) {
    const tag = make("span", "slot-tag" + (Number(slots[key]) === 0 ? " is-zero" : ""));
    tag.appendChild(make("b", "", key));
    tag.appendChild(make("i", "", String(slots[key])));
    el.appendChild(tag);
  });
}

function renderHlc(el, hlc) {
  if (!el) {
    return;
  }
  clear(el);
  const parts = String(hlc || "0:0:a").split(":");
  const labels = ["wall", "logical", "replica"];
  for (let i = 0; i < parts.length && i < labels.length; i += 1) {
    if (i > 0) {
      el.appendChild(make("span", "clock-sep", "/"));
    }
    const group = make("span", "clock-group");
    group.appendChild(make("i", "", labels[i]));
    group.appendChild(make("b", i === labels.length - 1 ? "clock-replica" : "", parts[i]));
    el.appendChild(group);
  }
}

function renderChips(el, items, prev) {
  clear(el);
  if (!items || items.length === 0) {
    el.appendChild(make("span", "empty-note", "no live elements — add an item"));
    return;
  }
  items.forEach(function (item) {
    const fresh = !prev || !prev.includes(item);
    el.appendChild(make("span", "chip" + (fresh ? " is-fresh" : ""), item));
  });
}

function renderDocFields(el, fields) {
  clear(el);
  if (!fields || fields.length === 0) {
    el.appendChild(make("span", "empty-note", "no fields yet — put a key and value"));
    return;
  }
  fields.forEach(function (field) {
    const row = make("div", "doc-row");
    row.appendChild(make("span", "doc-key", field.key));
    row.appendChild(make("span", "doc-kind kind-" + field.kind, field.kind));
    row.appendChild(make("span", "doc-value", field.kind === "null" ? "null" : field.value));
    el.appendChild(row);
  });
}

function renderSide(side, snap) {
  const data = snap[side];
  const body = side === "a" ? bodyA : bodyB;
  if (!data || !body) {
    return;
  }
  if (channel === "counter") {
    setBigValue(body.querySelector("[data-val]"), String(data.value));
    const pos = body.querySelector("[data-pos]");
    const neg = body.querySelector("[data-neg]");
    if (pos) {
      pos.textContent = data.positive !== undefined ? String(data.positive) : "0";
    }
    if (neg) {
      neg.textContent = data.negative !== undefined ? String(data.negative) : "0";
    }
    renderSlotTags(body.querySelector("[data-pos-slots]"), data.posSlots);
    renderSlotTags(body.querySelector("[data-neg-slots]"), data.negSlots);
    return;
  }
  if (channel === "register") {
    setBigValue(body.querySelector("[data-val]"), String(data.value));
    renderHlc(body.querySelector("[data-meta]"), data.hlc);
    return;
  }
  if (channel === "orset") {
    const items = data.elements || [];
    renderChips(body.querySelector("[data-chips]"), items, sideState[side].orset);
    sideState[side].orset = items.slice();
    const meta = body.querySelector("[data-meta]");
    if (meta) {
      const tags = Number(data.liveTags !== undefined ? data.liveTags : items.length);
      const graves = Number(data.tombstones || 0);
      meta.textContent =
        items.length + " live element" + (items.length === 1 ? "" : "s") +
        " / " + tags + " live tag" + (tags === 1 ? "" : "s") +
        " / " + graves + " tombstone" + (graves === 1 ? "" : "s");
    }
    return;
  }
  if (channel === "doc") {
    const fields = data.fields || [];
    const signature = JSON.stringify(fields);
    renderDocFields(body.querySelector("[data-fields]"), fields);
    const fieldsEl = body.querySelector("[data-fields]");
    if (fieldsEl && sideState[side].doc && sideState[side].doc !== signature) {
      retrigger(fieldsEl, "is-fresh", 520);
    }
    sideState[side].doc = signature;
    const meta = body.querySelector("[data-meta]");
    if (meta) {
      const ops = Number(data.ops || 0);
      meta.textContent =
        fields.length + " field" + (fields.length === 1 ? "" : "s") +
        " / " + ops + " op" + (ops === 1 ? "" : "s");
    }
    return;
  }
  const stage = body.querySelector("[data-text]");
  if (stage) {
    const text = data.text || "";
    if (sideState[side].text !== text) {
      retrigger(stage, "is-fresh", 480);
    }
    sideState[side].text = text;
    stage.textContent = text;
    stage.classList.toggle("is-empty", text.length === 0);
  }
  const meta = body.querySelector("[data-meta]");
  if (meta) {
    const visible = Number(data.visible !== undefined ? data.visible : 0);
    const items = Number(data.items || 0);
    const deleted = Number(data.deleted || 0);
    meta.textContent =
      visible + " visible char" + (visible === 1 ? "" : "s") +
      " / " + items + " item" + (items === 1 ? "" : "s") +
      " / " + deleted + " deleted";
  }
}

function renderVector(el, snap, key) {
  if (!el) {
    return;
  }
  const vec = snap[key] || [];
  clear(el);
  if (vec.length === 0) {
    el.classList.add("is-empty");
    el.textContent = channel === "doc" || channel === "text" ? "empty vector" : "full-state join";
    return;
  }
  el.classList.remove("is-empty");
  vec.forEach(function (pair) {
    const chip = make("span", "vec-chip");
    chip.appendChild(make("b", "", pair[0]));
    chip.appendChild(make("i", "", ":"));
    chip.appendChild(make("span", "", pair[1]));
    el.appendChild(chip);
  });
}

function setWireTag(text, live) {
  if (!wireMode) {
    return;
  }
  wireMode.textContent = text;
  wireMode.classList.toggle("is-live", !!live);
}

function appendLane(parent, from, to, metric) {
  const lane = make("div", "wire-lane");
  const dir = make("span", "wire-dir");
  dir.appendChild(make("b", "dir-a", from));
  dir.appendChild(make("i", "", "→"));
  dir.appendChild(make("b", "dir-b", to));
  lane.appendChild(dir);
  lane.appendChild(make("span", "wire-metric", metric));
  parent.appendChild(lane);
}

function appendHexDump(parent, hex, side) {
  const dump = make("div", "hex-dump");
  dump.setAttribute("aria-label", "wire bytes from replica " + side);
  const pairs = String(hex || "").match(/.{1,2}/g) || [];
  if (pairs.length === 0) {
    dump.appendChild(make("span", "wire-empty", "no bytes in this delta"));
  } else {
    pairs.forEach(function (pair) {
      dump.appendChild(make("span", "hex-byte", pair));
    });
  }
  parent.appendChild(dump);
}

function renderWire(sync) {
  if (!wireBox) {
    return;
  }
  clear(wireBox);
  wireBox.classList.toggle("is-idle", !sync);
  if (!sync) {
    setWireTag("idle", false);
    const idle = make("div", "wire-idle");
    idle.appendChild(make("b", "", "Awaiting exchange"));
    idle.appendChild(make("span", "", "Edit either replica, then press Sync now to inspect the payload."));
    wireBox.appendChild(idle);
    return;
  }
  const isDoc = sync.wire === "delta-bytes";
  const isText = sync.wire === "item-delta";
  setWireTag(isDoc ? "LEB128 bytes" : isText ? "item delta" : "state join", true);

  const head = make("div", "wire-head");
  head.appendChild(make("span", "wire-badge" + (isDoc ? " a" : isText ? " b" : ""), sync.wire));
  head.appendChild(make("span", "wire-order", "order: " + sync.mode + " / " + (sync.mode === "reverse" ? "B to A first" : "A to B first")));
  wireBox.appendChild(head);

  if (isDoc) {
    const frameA = make("div", "wire-frame");
    appendLane(frameA, "A", "B", sync.a2bBytes + " bytes / " + sync.a2bItems + " op" + (sync.a2bItems === 1 ? "" : "s"));
    appendHexDump(frameA, sync.a2bHex, "A to B");
    wireBox.appendChild(frameA);

    const frameB = make("div", "wire-frame");
    appendLane(frameB, "B", "A", sync.b2aBytes + " bytes / " + sync.b2aItems + " op" + (sync.b2aItems === 1 ? "" : "s"));
    appendHexDump(frameB, sync.b2aHex, "B to A");
    wireBox.appendChild(frameB);
    return;
  }
  if (isText) {
    const frameA = make("div", "wire-frame");
    appendLane(frameA, "A", "B", sync.a2bItems + " causal item" + (sync.a2bItems === 1 ? "" : "s"));
    frameA.appendChild(make("div", "wire-inline-note", "YATA item list; origins travel with each character."));
    wireBox.appendChild(frameA);

    const frameB = make("div", "wire-frame");
    appendLane(frameB, "B", "A", sync.b2aItems + " causal item" + (sync.b2aItems === 1 ? "" : "s"));
    frameB.appendChild(make("div", "wire-inline-note", "Origins are integrated on arrival; concurrent runs merge by replica id."));
    wireBox.appendChild(frameB);
    return;
  }
  const frame = make("div", "wire-frame join-frame");
  appendLane(frame, "A", "B", "full-state join");
  frame.appendChild(make("p", "wire-note", CHANNELS[channel].wireNote));
  wireBox.appendChild(frame);
}

function render(snap) {
  if (!snap || snap.error) {
    return;
  }
  renderSide("a", snap);
  renderSide("b", snap);
  renderVector(vecA, snap, "vectorA");
  renderVector(vecB, snap, "vectorB");
  if (convergeText) {
    convergeText.textContent = snap.converged ? "converged — identical visible state" : "diverged — two local views";
    convergeText.dataset.state = snap.converged ? "converged" : "diverged";
  }
  if (snap.converged) {
    setStatus(true, snap.sync ? "lattice locked" : "mirrors match");
    const plates = document.querySelectorAll(".replica");
    for (let i = 0; i < plates.length; i += 1) {
      plates[i].classList.remove("is-dirty");
    }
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
  if (labGrid) {
    labGrid.classList.toggle("is-offline", offline);
  }
  if (spine) {
    spine.classList.toggle("is-offline", offline);
  }
  if (linkLed) {
    linkLed.classList.toggle("is-offline", offline);
    const label = linkLed.querySelector("span");
    if (label) {
      label.textContent = offline ? "link cut" : "link up";
    }
  }
}

function updateOrderDisplay() {
  const rev = Boolean(reverseOrder && reverseOrder.checked);
  if (orderReadout) {
    orderReadout.textContent = rev ? "B to A first" : "A to B first";
  }
  if (labGrid) {
    labGrid.classList.toggle("is-reverse", rev);
  }
  if (spine) {
    spine.classList.toggle("is-reverse", rev);
  }
}

function playSync() {
  if (labGrid) {
    retrigger(labGrid, "is-syncing", 900);
  }
  if (spine) {
    retrigger(spine, "is-syncing", 900);
  }
  const plates = document.querySelectorAll(".replica");
  for (let i = 0; i < plates.length; i += 1) {
    retrigger(plates[i], "is-synced", 900);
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
    playSync();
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

function resetSideState() {
  sideState = {
    a: { orset: [], text: "", doc: "" },
    b: { orset: [], text: "", doc: "" }
  };
}

function resetChannel() {
  if (!runCommand) {
    return;
  }
  try {
    const snap = JSON.parse(runCommand("reset|" + channel));
    render(snap);
    if (labGrid) {
      labGrid.classList.remove("is-syncing");
    }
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
  resetSideState();
  updateLinkControls();
  if (labGrid) {
    labGrid.dataset.channel = channel;
  }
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
        if (labGrid) {
          labGrid.classList.remove("is-syncing");
        }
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
  if (reverseOrder) {
    reverseOrder.addEventListener("change", updateOrderDisplay);
  }
  updateOrderDisplay();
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
