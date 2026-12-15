// Chat de la page /assistant : l'historique reste dans la page, le serveur ne stocke rien.
(() => {
  const form = document.getElementById("chat-form");
  if (!form) return;
  const input = document.getElementById("chat-input");
  const button = document.getElementById("chat-send");
  const log = document.getElementById("chat-log");
  const error = document.getElementById("chat-error");
  const history = [];

  function bubble(role, text) {
    document.getElementById("chat-empty")?.remove();
    const p = document.createElement("p");
    p.className = `msg ${role}`;
    p.textContent = text;
    log.appendChild(p);
    log.scrollTop = log.scrollHeight;
    return p;
  }

  form.addEventListener("submit", async e => {
    e.preventDefault();
    const text = input.value.trim();
    if (!text) return;
    error.hidden = true;
    history.push({ role: "user", content: text });
    bubble("user", text);
    input.value = "";
    button.disabled = input.disabled = true;
    const pending = bubble("assistant pending", "…");
    try {
      const r = await fetch("/assistant", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ messages: history }),
      });
      const data = await r.json().catch(() => ({}));
      if (!r.ok || !data.reply) throw new Error(data.error || `Erreur ${r.status}`);
      pending.textContent = data.reply;
      pending.classList.remove("pending");
      history.push({ role: "assistant", content: data.reply });
    } catch (err) {
      pending.remove();
      history.pop();
      input.value = text;
      error.textContent = err.message;
      error.hidden = false;
    } finally {
      button.disabled = input.disabled = false;
      input.focus();
    }
  });
})();
