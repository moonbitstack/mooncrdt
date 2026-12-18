const statusEl = document.getElementById("homeStatus");
const statusText = statusEl ? statusEl.querySelector("span") : null;
const warnEl = document.getElementById("homeWarn");
const noteEl = document.getElementById("homeNote");
const valA = document.getElementById("homeAVal");
const valB = document.getElementById("homeBVal");
const meterA = document.getElementById("homeMeterA");
const meterB = document.getElementById("homeMeterB");

let runCommand = null;

function setStatus(ok, text) {
  if (!statusEl || !statusText) {
    return;
  }
  statusEl.classList.toggle("ok", ok);
  statusEl.classList.toggle("diverged", !ok);
  statusText.textContent = text;
}

function render(snapshot, syncLabel) {
  if (!snapshot || snapshot.error) {
    if (noteEl) {
      noteEl.textContent = snapshot && snapshot.error ? snapshot.error : "engine returned no state";
    }
    return;
  }
  const a = Number(snapshot.a.value);
  const b = Number(snapshot.b.value);
  if (valA) {
    valA.textContent = String(a);
  }
  if (valB) {
    valB.textContent = String(b);
  }
  if (meterA) {
    meterA.style.setProperty("--fill", Math.min(100, Math.max(0, (a / 12) * 100)) + "%");
  }
  if (meterB) {
    meterB.style.setProperty("--fill", Math.min(100, Math.max(0, (b / 12) * 100)) + "%");
  }
  if (snapshot.converged) {
    setStatus(true, snapshot.sync ? "lattice locked" : "mirrors match");
  } else {
    setStatus(false, "views diverged");
  }
  if (noteEl) {
    if (syncLabel) {
      noteEl.textContent = syncLabel;
    } else if (snapshot.converged) {
      noteEl.textContent = "Both replicas mirror the same state. Edit one side, then join.";
    } else {
      noteEl.textContent = "Local edits differ. Press Join to merge both views.";
    }
  }
}

function dispatch(command, syncLabel) {
  if (!runCommand) {
    return;
  }
  try {
    const snapshot = JSON.parse(runCommand(command));
    render(snapshot, syncLabel);
  } catch (error) {
    if (noteEl) {
      noteEl.textContent = "engine error: " + String(error);
    }
  }
}

function init(run) {
  runCommand = run;
  dispatch("reset|counter");
  const buttons = document.querySelectorAll("[data-home-act]");
  for (let i = 0; i < buttons.length; i += 1) {
    buttons[i].addEventListener("click", function (event) {
      const code = event.currentTarget.getAttribute("data-home-act");
      if (code === "a") {
        dispatch("act|counter|a|inc|1");
      } else if (code === "a3") {
        dispatch("act|counter|a|inc|3");
      } else if (code === "b") {
        dispatch("act|counter|b|inc|1");
      } else if (code === "b3") {
        dispatch("act|counter|b|inc|3");
      }
    });
  }
  const sync = document.getElementById("homeSync");
  if (sync) {
    sync.addEventListener("click", function () {
      dispatch("sync|counter|ordered", "state join · both replicas hold the same joined value");
    });
  }
  const reset = document.getElementById("homeReset");
  if (reset) {
    reset.addEventListener("click", function () {
      dispatch("reset|counter");
    });
  }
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
