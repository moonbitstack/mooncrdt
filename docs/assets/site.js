(function () {
  "use strict";

  var root = document.documentElement;
  var THEME_KEY = "mooncrdt-theme";
  var TZ_KEY = "mooncrdt-tz";

  function stored(key) {
    try {
      return window.sessionStorage.getItem(key);
    } catch (e) {
      return null;
    }
  }

  function store(key, value) {
    try {
      window.sessionStorage.setItem(key, value);
    } catch (e) {
      /* session storage unavailable: keep in-memory only */
    }
  }

  var tzFormatter = null;
  function hourInZone(zone) {
    try {
      if (!tzFormatter || tzFormatter.zone !== zone) {
        tzFormatter = new Intl.DateTimeFormat("en-GB", {
          hour: "2-digit",
          hourCycle: "h23",
          timeZone: zone
        });
        tzFormatter.zone = zone;
      }
      var part = tzFormatter.formatToParts(new Date()).find(function (p) {
        return p.type === "hour";
      });
      return part ? parseInt(part.value, 10) : new Date().getHours();
    } catch (e) {
      return new Date().getHours();
    }
  }

  function defaultZone() {
    try {
      return Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
    } catch (e) {
      return "UTC";
    }
  }

  function getPref() {
    var value = stored(THEME_KEY);
    return value === "light" || value === "dark" || value === "scheduled" ? value : "system";
  }

  function getZone() {
    return stored(TZ_KEY) || defaultZone();
  }

  function resolveTheme() {
    var pref = getPref();
    if (pref === "light" || pref === "dark") {
      return pref;
    }
    if (pref === "scheduled") {
      var hour = hourInZone(getZone());
      return hour >= 7 && hour < 19 ? "light" : "dark";
    }
    var mq = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)");
    return mq && mq.matches ? "dark" : "light";
  }

  function applyTheme() {
    var pref = getPref();
    root.setAttribute("data-theme-pref", pref);
    root.setAttribute("data-theme", resolveTheme());
    var buttons = document.querySelectorAll("[data-theme-choice]");
    for (var i = 0; i < buttons.length; i += 1) {
      buttons[i].setAttribute("aria-pressed", buttons[i].getAttribute("data-theme-choice") === pref ? "true" : "false");
    }
    var input = document.getElementById("tzInput");
    if (input) {
      input.value = getZone();
    }
  }

  function initTheme() {
    applyTheme();
    var buttons = document.querySelectorAll("[data-theme-choice]");
    for (var i = 0; i < buttons.length; i += 1) {
      buttons[i].addEventListener("click", function (event) {
        var choice = event.currentTarget.getAttribute("data-theme-choice");
        store(THEME_KEY, choice);
        applyTheme();
      });
    }
    var input = document.getElementById("tzInput");
    if (input) {
      input.addEventListener("change", function () {
        var value = input.value.trim() || defaultZone();
        store(TZ_KEY, value);
        applyTheme();
      });
    }
    if (window.matchMedia) {
      var mq = window.matchMedia("(prefers-color-scheme: dark)");
      var onChange = function () {
        if (getPref() === "system") {
          applyTheme();
        }
      };
      if (mq.addEventListener) {
        mq.addEventListener("change", onChange);
      } else if (mq.addListener) {
        mq.addListener(onChange);
      }
    }
    window.setInterval(function () {
      if (getPref() === "scheduled") {
        applyTheme();
      }
    }, 60000);
  }

  function initScrollbar() {
    var mark = function () {
      if (window.scrollY <= 2) {
        root.classList.add("at-top");
      } else {
        root.classList.remove("at-top");
      }
    };
    window.addEventListener("scroll", mark, { passive: true });
    mark();
  }

  function initSelectionGuards() {
    document.addEventListener("dragstart", function (event) {
      event.preventDefault();
    });
    document.addEventListener("keydown", function (event) {
      var key = event.key && event.key.toLowerCase();
      if ((event.ctrlKey || event.metaKey) && key === "a") {
        var target = event.target;
        var tag = target && target.tagName ? target.tagName.toLowerCase() : "";
        if (tag === "input" || tag === "textarea" || (target && target.isContentEditable)) {
          return;
        }
        event.preventDefault();
        var selection = window.getSelection ? window.getSelection() : null;
        var anchor = selection && selection.anchorNode ? selection.anchorNode : null;
        var pre = anchor && anchor.nodeType === 1 ? anchor.closest("pre") : anchor && anchor.parentElement ? anchor.parentElement.closest("pre") : null;
        if (pre) {
          var range = document.createRange();
          range.selectNodeContents(pre);
          if (selection) {
            selection.removeAllRanges();
            selection.addRange(range);
          }
        } else if (selection) {
          selection.removeAllRanges();
        }
      }
    });
  }

  function initCopyButtons() {
    var buttons = document.querySelectorAll("[data-copy]");
    for (var i = 0; i < buttons.length; i += 1) {
      buttons[i].addEventListener("click", function (event) {
        var button = event.currentTarget;
        var frame = button.closest(".code-frame");
        var pre = frame ? frame.querySelector("pre") : null;
        if (!pre) {
          return;
        }
        var text = pre.textContent || "";
        var original = button.textContent;
        var done = function (ok) {
          button.textContent = ok ? "Copied" : "Copy failed";
          window.setTimeout(function () {
            button.textContent = original;
          }, 1400);
        };
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(text).then(function () {
            done(true);
          }, function () {
            done(false);
          });
        } else {
          done(false);
        }
      });
    }
  }

  function initApiFilter() {
    var input = document.getElementById("apiFilter");
    if (!input) {
      return;
    }
    var count = document.getElementById("apiCount");
    var empty = document.getElementById("apiEmpty");
    var items = Array.prototype.slice.call(document.querySelectorAll(".api-item"));
    var packages = Array.prototype.slice.call(document.querySelectorAll(".api-package"));
    var total = items.length;
    var update = function () {
      var query = input.value.trim().toLowerCase();
      var visible = 0;
      for (var i = 0; i < items.length; i += 1) {
        var item = items[i];
        var hit = query === "" || item.textContent.toLowerCase().indexOf(query) !== -1;
        item.style.display = hit ? "" : "none";
        if (hit) {
          visible += 1;
        }
      }
      for (var p = 0; p < packages.length; p += 1) {
        var shown = packages[p].querySelectorAll(".api-item:not([style*='display: none'])").length;
        packages[p].style.display = shown > 0 ? "" : "none";
      }
      if (count) {
        count.textContent = visible + " / " + total + " entries";
      }
      if (empty) {
        empty.classList.toggle("show", visible === 0);
      }
    };
    input.addEventListener("input", update);
    update();
  }

  initTheme();
  initScrollbar();
  initSelectionGuards();
  initCopyButtons();
  initApiFilter();
})();
