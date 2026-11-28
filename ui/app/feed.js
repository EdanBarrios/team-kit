// Live data for the page. When `agentchat serve` is running, poll /api/state every 2s, set window.TEAM and
// fire a `team:update` event on window (event.detail is the new TEAM). When it isn't (the page opened as a
// file, or served by something else), do nothing: the page keeps sample.js.
// When it stops answering, fire `team:offline` (the page shows "Disconnected since ...").
// window.teamPost(text) posts to the team channel as this machine's human; it resolves to the server's reply.
(function () {
  "use strict";
  var live = false;
  function tick() {
    fetch("/api/state", { cache: "no-store" })
      .then(function (r) { if (!r.ok) throw new Error(r.status); return r.json(); })
      .then(function (team) {
        if (team.source !== "live") {
          if (live) throw new Error("not live");   // it was live: say so and keep trying, don't freeze
          return;                                  // never was (served by something else): keep sample.js
        }
        live = true;
        window.TEAM = team;
        window.dispatchEvent(new CustomEvent("team:update", { detail: team }));
        setTimeout(tick, 2000);
      })
      .catch(function () {   // keep trying once the server has answered, and let the page say it's disconnected
        if (!live) return;
        window.dispatchEvent(new CustomEvent("team:offline"));
        setTimeout(tick, 2000);
      });
  }
  window.teamPost = function (text) {
    return fetch("/api/post", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ text: text }) })
      .then(function (r) { return r.json(); });
  };
  if (location.protocol === "http:" || location.protocol === "https:") tick();
})();
