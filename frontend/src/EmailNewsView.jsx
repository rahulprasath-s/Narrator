import React from "react";
import { Mail } from "lucide-react";

export default function EmailNewsView() {
  return (
    <section className="news-view" aria-labelledby="email-news-heading">
      <div className="news-heading">
        <div>
          <h1 id="email-news-heading">Email News</h1>
          <p>Find AI stories in your newsletters and listen to a short brief.</p>
        </div>
      </div>
      <div className="news-empty card">
        <Mail size={28} aria-hidden="true" />
        <h2>Gmail is not connected yet</h2>
      </div>
    </section>
  );
}
