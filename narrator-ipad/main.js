import { setupEmail } from "./email.js";
import { initializeApp } from "firebase/app";
import {
  getAuth,
  GoogleAuthProvider,
  onAuthStateChanged,
  signInWithPopup,
  signOut,
} from "firebase/auth";

const auth = getAuth(initializeApp(__FIREBASE_WEB__));
const provider = new GoogleAuthProvider();
provider.setCustomParameters({ prompt: "select_account" });
const login = document.querySelector("#signin");
const logout = document.querySelector("#logout");
const status = document.querySelector("#status");
const welcome = document.querySelector("main");
const brief = document.querySelector("#brief");
const showSections = setupEmail(auth, brief);
const day = document.querySelector("#day");
const notice = document.querySelector("#notice");
const stories = document.querySelector("#stories");
const today = new Date();
day.value = day.max = [
  today.getFullYear(),
  String(today.getMonth() + 1).padStart(2, "0"),
  String(today.getDate()).padStart(2, "0"),
].join("-");
let request;
const heading = document.querySelector("h1");
login.onclick = async () => {
  login.disabled = true;
  try {
    await signInWithPopup(auth, provider);
  } catch (e) {
    status.textContent =
      "Sign-in did not finish (" + e.code + "). Please try again.";
    login.disabled = false;
  }
};
logout.onclick = () => signOut(auth);
onAuthStateChanged(auth, async (user) => {
  request?.abort();
  stories.replaceChildren();
  welcome.hidden = false;
  showSections(false);
  document.querySelector(".copy").append(logout);
  login.hidden = !!user;
  login.disabled = false;
  logout.hidden = !user;
  heading.textContent = "Welcome to Narrator";
  if (!user) {
    status.textContent = "Sign in to access your AI Brief and Email News.";
    return;
  }
  status.textContent = "Checking access…";
  try {
    const token = await user.getIdToken();
    const response = await fetch("/api/session", {
      headers: { Authorization: "Bearer " + token },
      cache: "no-store",
      redirect: "error",
      signal: AbortSignal.timeout(20000),
    });
    const verified = response.ok && (await response.json()).ok === true;
    if (auth.currentUser !== user) return;
    if (verified) {
      welcome.hidden = true;
      showSections(true);
      document.querySelector("header").append(logout);
      loadBrief();
    } else {
      status.textContent =
        response.status === 403
          ? "This account doesn’t have access. Sign out and choose your Narrator account."
          : "Could not confirm access (HTTP " + response.status + ").";
    }
  } catch {
    if (auth.currentUser === user)
      status.textContent = "Could not reach Narrator. Refresh to try again.";
  }
});

let saves = 0;
const refresh = document.querySelector("#refresh");
function readingMenu(story, date) {
  const picker = document.createElement("select");
  picker.setAttribute("aria-label", "Reading status for " + story.title);
  const message = document.createElement("span");
  message.setAttribute("role", "status");
  const choices = {
    "NOT YET": "Not yet",
    "In Progress": "In progress",
    READ: "Read",
    "NOT INTERESTED": "Not interested",
  };
  for (const [value, label] of Object.entries(choices))
    picker.add(new Option(label, value));
  let saved = story.status || "NOT YET";
  if (!Object.hasOwn(choices, saved)) picker.add(new Option(saved, saved));
  picker.value = saved;
  picker.onclick = (event) => event.stopPropagation();
  picker.onchange = async () => {
    const value = picker.value;
    if (value === saved) return;
    message.textContent = "Saving…";
    picker.disabled = day.disabled = refresh.disabled = true;
    saves++;
    try {
      const token = await auth.currentUser.getIdToken();
      const response = await fetch("/api/news/" + date, {
        method: "PATCH",
        headers: {
          Authorization: "Bearer " + token,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ id: story.id, status: value }),
        redirect: "error",
        signal: AbortSignal.timeout(35000),
      });
      const result = await response.json();
      if (!response.ok || result.status !== value || result.id !== story.id) {
        message.textContent =
          result.detail || "Could not confirm. Tap Refresh.";
        return;
      }
      saved = value;
      message.textContent = "Saved";
    } catch {
      message.textContent = "Could not confirm. Tap Refresh.";
    } finally {
      picker.value = saved;
      picker.disabled = false;
      day.disabled = refresh.disabled = --saves > 0;
    }
  };
  return [picker, message];
}

function storyCard(story, index) {
  const card = document.createElement("details");
  const title = document.createElement("summary");
  const number = document.createElement("span");
  number.textContent = String(index + 1).padStart(2, "0");
  const text = document.createElement("strong");
  text.textContent = story.title || "Untitled story";
  const meta = document.createElement("small");
  meta.className = "reading";
  meta.append(story.source || "", ...readingMenu(story, day.value));
  text.append(meta);
  title.append(number, text);
  const body = document.createElement("p");
  body.textContent =
    story.summary?.trim() ||
    story.description?.trim() ||
    "No summary available.";
  card.append(title, body);
  if (story.url && URL.canParse(story.url)) {
    const url = new URL(story.url);
    if (
      ["https:", "http:"].includes(url.protocol) &&
      !url.username &&
      !url.password
    ) {
      const link = document.createElement("a");
      link.href = url.href;
      link.target = "_blank";
      link.rel = "noopener noreferrer";
      link.textContent = "Read original at " + url.hostname + " ↗";
      card.append(link);
    }
  }
  return card;
}

async function loadBrief() {
  request?.abort();
  stories.replaceChildren();
  const user = auth.currentUser;
  if (!user || brief.hidden) return;
  if (!day.value || !day.validity.valid) {
    notice.textContent = "Choose today or an earlier date.";
    return;
  }
  const date = day.value;
  request = new AbortController();
  const { signal } = request;
  const timeout = setTimeout(() => {
    if (!signal.aborted) {
      request.abort();
      notice.textContent = "Loading took too long. Tap Refresh to retry.";
    }
  }, 25000);
  notice.textContent = "Loading your brief…";
  try {
    const token = await user.getIdToken();
    const response = await fetch("/api/news/" + date, {
      headers: { Authorization: "Bearer " + token },
      cache: "no-store",
      redirect: "error",
      signal,
    });
    if (!response.ok) {
      if (!signal.aborted)
        notice.textContent =
          "Could not load the brief (HTTP " +
          response.status +
          "). Tap Refresh to retry.";
      return;
    }
    const data = await response.json();
    if (signal.aborted || user !== auth.currentUser) return;
    if (data.date !== date || !Array.isArray(data.stories)) throw Error();
    stories.replaceChildren(...data.stories.map(storyCard));
    notice.textContent = data.stories.length
      ? data.stories.length +
        (data.stories.length === 1 ? " story" : " stories")
      : "No stories for this date. Try an earlier day.";
  } catch {
    if (!signal.aborted)
      notice.textContent = "Could not load this brief. Tap Refresh to retry.";
  } finally {
    clearTimeout(timeout);
  }
}
day.onchange = loadBrief;
document.querySelector("#refresh").onclick = loadBrief;
