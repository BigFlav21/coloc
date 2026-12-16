// Chat de la page /assistant : l'historique reste dans la page, le serveur ne stocke rien.
(() => {
  const form = document.getElementById("chat-form");
  if (!form) return;
  const input = document.getElementById("chat-input");
  const button = document.getElementById("chat-send");
  const log = document.getElementById("chat-log");
  const error = document.getElementById("chat-error");
  const stop = document.getElementById("chat-stop");
  const history = [];
  let controller = null;

  // Entrée envoie, Maj+Entrée va à la ligne. Sur écran tactile, Entrée va à la ligne.
  const touch = matchMedia("(pointer: coarse)");
  input.addEventListener("keydown", e => {
    if (e.key !== "Enter" || e.shiftKey || e.isComposing || touch.matches) return;
    e.preventDefault();
    if (!button.disabled) form.requestSubmit();
  });
  // Le champ grandit avec le texte (hauteur maximale dans styles.css).
  function resize() {
    input.style.height = "auto";
    input.style.height = `${input.scrollHeight + 2}px`;
  }
  input.addEventListener("input", resize);
  stop.addEventListener("click", () => controller?.abort());

  function showFiles(names) {
    document.getElementById("chat-files").replaceChildren(...names.map(name => {
      const li = document.createElement("li");
      const a = document.createElement("a");
      a.href = `/assistant/files/${encodeURIComponent(name)}`;
      a.download = name;
      a.textContent = name;
      li.appendChild(a);
      return li;
    }));
  }

  function bubble(role, text) {
    document.getElementById("chat-empty")?.remove();
    const p = document.createElement("div");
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
    const sent = bubble("user", text);
    input.value = "";
    resize();
    button.disabled = input.disabled = true;
    button.hidden = true;
    stop.hidden = false;
    controller = new AbortController();
    const pending = bubble("assistant pending", "…");
    try {
      const r = await fetch("/assistant", {
        method: "POST",
        signal: controller.signal,
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ messages: history }),
      });
      const data = await r.json().catch(() => ({}));
      if (!r.ok || !data.reply) throw new Error(data.error || `Erreur ${r.status}`);
      // HTML produit par le serveur (app/markdown.py), qui échappe tout HTML venant du modèle.
      pending.innerHTML = data.html;
      pending.classList.remove("pending");
      if (data.files) showFiles(data.files);
      log.scrollTop = log.scrollHeight;
      history.push({ role: "assistant", content: data.reply });
    } catch (err) {
      pending.remove();
      sent.remove(); // le texte revient dans le champ
      history.pop();
      input.value = text;
      resize();
      if (err.name !== "AbortError") {
        error.textContent = err.message;
        error.hidden = false;
      }
    } finally {
      button.disabled = input.disabled = false;
      button.hidden = false;
      stop.hidden = true;
      input.focus();
    }
  });
})();
