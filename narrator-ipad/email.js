export function setupEmail(auth, brief) {
  const nav = document.querySelector("nav"),
    email = document.querySelector("#email"),
    check = document.querySelector("#check"),
    list = document.querySelector("#letters"),
    message = document.querySelector("#mail-status");
  const editions = document.querySelector("#editions"),
    issues = document.querySelector("#issues"),
    refresh = document.querySelector("#refresh-editions"),
    notice = document.querySelector("#edition-status");
  const [news, mail, publicTab] = nav.querySelectorAll("button");
  function tab(showEmail, showIssues = false) {
    editions.hidden = !showIssues;
    publicTab.setAttribute("aria-pressed", String(showIssues));
    brief.hidden = showEmail || showIssues;
    email.hidden = !showEmail;
    news.setAttribute("aria-pressed", String(!showEmail && !showIssues));
    mail.setAttribute("aria-pressed", String(showEmail));
  }
  news.onclick = () => tab(false);
  mail.onclick = () => tab(true);
  publicTab.onclick = () => {
    tab(false, true);
    if (!issues.childElementCount && !refresh.disabled) refresh.click();
  };
  refresh.onclick = async () => {
    const active = session;
    refresh.disabled = true;
    notice.textContent = "Checking public editions…";
    try {
      const data = await post("/api/publications");
      if (active !== session) return;
      issues.replaceChildren(...data.newsletters.map(newsletter));
      notice.textContent =
        "Latest public editions · Generate brief sends the selected text to NVIDIA NIM.";
    } catch (error) {
      if (active === session) notice.textContent = error.message;
    } finally {
      if (active === session) refresh.disabled = false;
    }
  };
  let session;
  async function post(path = "/api/email/newsletters", payload) {
    const token = await auth.currentUser.getIdToken();
    const response = await fetch(path, {
      method: path === "/api/publications" ? "GET" : "POST",
      body: payload ? JSON.stringify(payload) : undefined,
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer " + token,
      },
      redirect: "error",
      cache: "no-store",
      signal: AbortSignal.timeout(105000),
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.detail || "Try again.");
    return data;
  }
  function newsletter({ id, subject, sender, url, body, preview }) {
    const card = document.createElement("article");
    const by = document.createElement("small"),
      title = document.createElement("h2"),
      button = document.createElement("button"),
      result = document.createElement("div");
    by.textContent = sender;
    title.textContent = subject || "Newsletter";
    button.textContent = "Generate brief";
    result.setAttribute("role", "status");
    card.append(by, title);
    const paste = document.createElement("textarea");
    if (url) {
      const link = document.createElement("a");
      link.href = url;
      link.target = "_blank";
      link.rel = "noopener noreferrer";
      link.textContent = "Open original ↗";
      card.append(link);
      if (preview) {
        const p = document.createElement("p");
        p.textContent = preview;
        card.append(p);
      }
      if (!body) {
        paste.placeholder =
          "Preview only. Paste the full issue here to summarize.";
        paste.maxLength = 32000;
        paste.setAttribute("aria-label", "Paste issue from " + sender);
        button.disabled = true;
        paste.oninput = () => {
          button.disabled = !paste.value.trim();
        };
        card.append(paste);
      }
    }
    button.onclick = async () => {
      paste.disabled = true;
      button.disabled = true;
      result.textContent = "Generating your brief…";
      try {
        const { script } = url
          ? await post("/api/publications/summary", {
              sender,
              subject,
              body: body || paste.value,
            })
          : await post("/api/email/newsletters/" + id + "/summary");
        result.textContent = script;
        button.remove();
        paste.remove();
      } catch (error) {
        result.textContent = error.message;
        paste.disabled = false;
        button.disabled = false;
      }
    };
    card.append(button, result);
    return card;
  }
  check.onclick = async () => {
    const active = session;
    check.disabled = true;
    list.replaceChildren();
    message.textContent = "Checking Gmail…";
    try {
      const { newsletters } = await post();
      if (active !== session) return;
      message.textContent = newsletters.length
        ? "Generate brief sends the selected newsletter to NVIDIA NIM."
        : "No matching newsletters found.";
      list.replaceChildren(...newsletters.map(newsletter));
    } catch (error) {
      if (active === session) message.textContent = error.message;
    } finally {
      if (active === session) check.disabled = false;
    }
  };
  return (enabled) => {
    session = Symbol();
    nav.hidden = !enabled;
    tab(false);
    issues.replaceChildren();
    refresh.disabled = false;
    notice.textContent = "";
    brief.hidden = !enabled;
    check.disabled = false;
    list.replaceChildren();
    message.textContent =
      "Check Gmail for your latest AI newsletters. Messages stay unread.";
  };
}
