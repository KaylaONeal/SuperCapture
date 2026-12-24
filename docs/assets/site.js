(function () {
  var storageKey = "supercapture-site-lang";
  var params = new URLSearchParams(window.location.search);
  var queryLang = params.get("lang");
  var saved = null;
  try {
    saved = window.localStorage.getItem(storageKey);
  } catch (e) {}

  var browserLang = (navigator.language || "en").toLowerCase();
  var initial = queryLang || saved || (browserLang.indexOf("zh") === 0 ? "zh-Hans" : "en");
  if (initial !== "en" && initial !== "zh-Hans") {
    initial = "en";
  }

  function applyLang(lang) {
    document.documentElement.lang = lang;
    var nodes = document.querySelectorAll("[data-language]");
    for (var i = 0; i < nodes.length; i++) {
      var match = nodes[i].getAttribute("data-language") === lang;
      nodes[i].hidden = !match;
    }
    var buttons = document.querySelectorAll("[data-lang-btn]");
    for (var j = 0; j < buttons.length; j++) {
      var active = buttons[j].getAttribute("data-lang-btn") === lang;
      buttons[j].setAttribute("aria-pressed", active ? "true" : "false");
    }
    try {
      window.localStorage.setItem(storageKey, lang);
    } catch (e) {}
  }

  document.addEventListener("DOMContentLoaded", function () {
    applyLang(initial);
    var buttons = document.querySelectorAll("[data-lang-btn]");
    for (var i = 0; i < buttons.length; i++) {
      buttons[i].addEventListener("click", function (ev) {
        var next = ev.currentTarget.getAttribute("data-lang-btn");
        applyLang(next);
      });
    }
  });
})();
