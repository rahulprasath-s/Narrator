import React, { useEffect, useRef, useState } from "react";
import { RefreshCw } from "lucide-react";
import { api } from "./api.mjs";
import HighlightedScript from "./HighlightedScript.jsx";
import Player from "./Player.jsx";
import { useSpeech } from "./useSpeech.js";

const NEWSLETTER_LIMIT = 8;

export default function EmailNewsView({ publicIssues = false }) {
  const [pasted, setPasted] = useState({});
  const [batch, setBatch] = useState(null);
  const [loadError, setLoadError] = useState("");
  const [attempt, setAttempt] = useState(0);
  const [briefs, setBriefs] = useState({});
  const [activeIndex, setActiveIndex] = useState(null);
  const [pendingIndex, setPendingIndex] = useState(null);
  const summaryRequest = useRef(null);
  const script = briefs[activeIndex]?.script ?? "";
  const speech = useSpeech(script, { storyId: activeIndex });

  useEffect(() => {
    const controller = new AbortController();
    // Defer until after React's development-only setup/cleanup cycle.
    const timer = window.setTimeout(async () => {
      try {
        const result = publicIssues
          ? await api("/publications", { signal: controller.signal })
          : await api("/email/newsletters", {
              method: "POST",
              headers: { "Content-Type": "application/json" },
              body: JSON.stringify({ limit: NEWSLETTER_LIMIT }),
              signal: controller.signal,
            });
        if (!controller.signal.aborted) setBatch(result);
      } catch (failure) {
        if (!controller.signal.aborted) setLoadError(failure.message);
      }
    }, 0);
    return () => {
      window.clearTimeout(timer);
      controller.abort();
      summaryRequest.current?.abort();
    };
  }, [attempt, publicIssues]);

  function reloadNewsletters() {
    speech.stop();
    setPasted({});
    setBatch(null);
    setLoadError("");
    setBriefs({});
    setActiveIndex(null);
    setPendingIndex(null);
    setAttempt((value) => value + 1);
  }

  async function generateBrief(index) {
    if (!batch || summaryRequest.current) return;
    speech.stop();
    if (briefs[index]?.script) {
      setActiveIndex(activeIndex === index ? null : index);
      return;
    }
    setActiveIndex(index);

    const controller = new AbortController();
    summaryRequest.current = controller;
    setPendingIndex(index);
    setBriefs((current) => ({ ...current, [index]: null }));
    try {
      const { sender, subject, body } = batch.newsletters[index];
      const result = await api(
        publicIssues
          ? "/publications/summary"
          : `/email/newsletters/${batch.id}/summary`,
        {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(
            publicIssues
              ? { sender, subject, body: body || pasted[index] }
              : { selected: [index] },
          ),
          signal: controller.signal,
        },
      );
      if (!controller.signal.aborted) {
        setBriefs((current) => ({
          ...current,
          [index]: { script: result.script },
        }));
      }
    } catch (failure) {
      if (!controller.signal.aborted) {
        setBriefs((current) => ({
          ...current,
          [index]: { error: failure.message, expired: failure.status === 404 },
        }));
      }
    } finally {
      if (summaryRequest.current === controller) {
        summaryRequest.current = null;
        if (!controller.signal.aborted) setPendingIndex(null);
      }
    }
  }

  return (
    <section className="news-view" aria-labelledby="email-news-heading">
      <div className="news-heading">
        <div>
          <h1 id="email-news-heading">
            {publicIssues ? "AI Newsletters" : "Email News"}
          </h1>
          <p>
            {publicIssues
              ? "Latest public editions · No Gmail connection required"
              : "Find AI stories in your newsletters and listen to a short brief."}
          </p>
        </div>
        <button
          type="button"
          className="new-button"
          onClick={reloadNewsletters}
          disabled={(!batch && !loadError) || pendingIndex !== null}
        >
          <RefreshCw size={14} aria-hidden="true" />
          Refresh
        </button>
      </div>

      {loadError ? (
        <div className="error-banner" role="alert">
          <span>{loadError}</span>
        </div>
      ) : !batch ? (
        <div className="news-empty card" role="status">
          {publicIssues ? "Checking public editions…" : "Checking Gmail…"}
        </div>
      ) : batch.newsletters.length === 0 ? (
        <div className="news-empty card">
          No matching newsletters in your inbox from the last 14 days.
        </div>
      ) : (
        <>
          <ul
            className="email-news-sources card"
            aria-label={
              publicIssues
                ? "Public newsletters"
                : "Newsletters from your inbox"
            }
          >
            {batch.newsletters.map(
              ({ sender, subject, url, body, preview }, index) => {
                const brief = briefs[index];
                const isOpen = activeIndex === index && Boolean(brief?.script);
                const action =
                  pendingIndex === index
                    ? "Generating…"
                    : isOpen
                      ? "Hide brief"
                      : brief?.script
                        ? "View brief"
                        : "Generate brief";
                return (
                  <li key={index}>
                    <div className="email-news-row">
                      <div className="email-news-subject">
                        <h2>{subject}</h2>
                        <p>
                          {sender}{" "}
                          {url && (
                            <a
                              className="edition-link"
                              href={url}
                              target="_blank"
                              rel="noopener noreferrer"
                            >
                              Open original ↗
                            </a>
                          )}
                        </p>
                        {preview && <p>{preview}</p>}
                        {publicIssues && !body && !brief?.script && (
                          <textarea
                            className="issue-paste"
                            aria-label={"Paste issue from " + sender}
                            placeholder="Preview only. Paste the full issue here to summarize."
                            maxLength={32000}
                            disabled={pendingIndex !== null}
                            value={pasted[index] || ""}
                            onChange={(event) =>
                              setPasted({
                                ...pasted,
                                [index]: event.target.value,
                              })
                            }
                          />
                        )}
                      </div>
                      <button
                        type="button"
                        className="new-button"
                        disabled={
                          pendingIndex !== null ||
                          (publicIssues &&
                            !body &&
                            !pasted[index]?.trim() &&
                            !brief?.script)
                        }
                        aria-label={`${action}: ${subject}`}
                        aria-expanded={brief?.script ? isOpen : undefined}
                        onClick={() => generateBrief(index)}
                      >
                        {action}
                      </button>
                    </div>
                    {pendingIndex === index && (
                      <p className="news-footnote" role="status">
                        Writing your brief…
                      </p>
                    )}
                    {brief?.error && (
                      <div className="error-banner" role="alert">
                        <span>{brief.error}</span>
                        {!publicIssues && brief.expired && (
                          <button
                            type="button"
                            className="new-button"
                            onClick={reloadNewsletters}
                            disabled={pendingIndex !== null}
                          >
                            Reload inbox
                          </button>
                        )}
                      </div>
                    )}
                    {isOpen && (
                      <section
                        className="email-news-brief"
                        aria-label={`Brief for ${subject}`}
                      >
                        <HighlightedScript
                          text={script}
                          activeRange={speech.activeRange}
                        />
                        <div className="news-reader-player">
                          <Player text={script} speech={speech} />
                        </div>
                      </section>
                    )}
                  </li>
                );
              },
            )}
          </ul>
          <p className="news-footnote">
            Generate brief sends that newsletter’s text to NVIDIA NIM.
          </p>
        </>
      )}
    </section>
  );
}
