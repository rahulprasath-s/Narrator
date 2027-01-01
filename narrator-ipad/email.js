export function setupEmail(auth, brief) {
  const nav = document.querySelector("nav"),
    email = document.querySelector("#email"),
    check = document.querySelector("#check"),
    list = document.querySelector("#letters"),
    message = document.querySelector("#mail-status");
  const [news, mail] = nav.querySelectorAll("button");
  function tab(showEmail) {
    brief.hidden = showEmail;
    email.hidden = !showEmail;
    news.setAttribute("aria-pressed", String(!showEmail));
    mail.setAttribute("aria-pressed", String(showEmail));
  }
  news.onclick = () => tab(false);
  mail.onclick = () => tab(true);
  let session;
  async function post(path = "") {
    const token = await auth.currentUser.getIdToken();
    const response = await fetch("/api/email/newsletters" + path, {
      method: "POST",
      headers: { Authorization: "Bearer " + token },
      redirect: "error",
      cache: "no-store",
      signal: AbortSignal.timeout(105000),
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.detail || "Try again.");
    return data;
  }
  function newsletter({ id, subject, sender }) {
    const card = document.createElement("article");
    const by = document.createElement("small"),
      title = document.createElement("h2"),
      button = document.createElement("button"),
      result = document.createElement("div");
    by.textContent = sender;
    title.textContent = subject || "Newsletter";
    button.textContent = "Generate brief";
    result.setAttribute("role", "status");
    button.onclick = async () => {
      button.disabled = true;
      result.textContent = "Generating your brief…";
      try {
        const { script } = await post("/" + id + "/summary");
        result.textContent = script;
        button.remove();
      } catch (error) {
        result.textContent = error.message;
        button.disabled = false;
      }
    };
    card.append(by, title, button, result);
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
    brief.hidden = !enabled;
    check.disabled = false;
    list.replaceChildren();
    message.textContent =
      "Check Gmail for your latest AI newsletters. Messages stay unread.";
  };
}
