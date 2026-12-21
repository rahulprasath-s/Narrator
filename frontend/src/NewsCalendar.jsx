import React, { useEffect, useState } from "react";
import { ChevronLeft, ChevronRight } from "lucide-react";
import { api } from "./api.mjs";
import { calendarDays, shiftMonth } from "./news.mjs";

const weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const monthFormat = new Intl.DateTimeFormat(undefined, {
  month: "long",
  year: "numeric",
  timeZone: "UTC",
});
const dayFormat = new Intl.DateTimeFormat(undefined, {
  dateStyle: "full",
  timeZone: "UTC",
});

export default function NewsCalendar({
  month,
  day,
  today,
  brief,
  revision,
  onMonthChange,
  onDayChange,
}) {
  const [snapshot, setSnapshot] = useState(null);
  const archive = snapshot?.month === month ? snapshot : null;
  const progress = archive?.days;
  const selectedCount =
    brief?.date === day && brief.stories.length
      ? brief.stories.filter(({ status }) => {
          const value = status?.trim().toUpperCase();
          return Boolean(value) && value !== "NOT YET";
        }).length
      : undefined;
  const cells = calendarDays(month);

  useEffect(() => {
    const controller = new AbortController();
    api(`/news/calendar/${month}`, { signal: controller.signal })
      .then(({ days }) => {
        if (!controller.signal.aborted) setSnapshot({ month, days });
      })
      .catch(() => {
        if (!controller.signal.aborted) {
          setSnapshot({
            month,
            error: "Couldn’t load reading progress. Use Refresh to try again.",
          });
        }
      });
    return () => controller.abort();
  }, [month, revision]);

  useEffect(() => {
    if (selectedCount === undefined || day.slice(0, 7) !== month) return;
    setSnapshot((current) => {
      if (
        current?.month !== month ||
        !current.days ||
        current.days[day] === selectedCount
      )
        return current;
      return { ...current, days: { ...current.days, [day]: selectedCount } };
    });
  }, [day, month, selectedCount, archive?.month, revision]);

  return (
    <section className="brief-calendar" aria-labelledby="brief-month">
      <header className="brief-calendar-header">
        <div>
          <h2 id="brief-month" aria-live="polite">
            {monthFormat.format(new Date(`${month}-01T00:00:00Z`))}
          </h2>
          <p>Brief progress · Any status beyond Not yet</p>
        </div>
        <div className="brief-calendar-nav">
          <button
            type="button"
            className="news-today"
            onClick={() => onDayChange(today)}
          >
            Today
          </button>
          <button
            type="button"
            className="icon-button"
            aria-label="Previous month"
            disabled={month === "0001-01"}
            onClick={() => onMonthChange(shiftMonth(month, -1))}
          >
            <ChevronLeft size={17} />
          </button>
          <button
            type="button"
            className="icon-button"
            aria-label="Next month"
            disabled={month === "9999-12"}
            onClick={() => onMonthChange(shiftMonth(month, 1))}
          >
            <ChevronRight size={17} />
          </button>
        </div>
      </header>
      <div className="brief-calendar-grid" aria-busy={!archive}>
        {weekdays.map((weekday) => (
          <span className="brief-calendar-weekday" key={weekday}>
            {weekday}
          </span>
        ))}
        {cells.map((date, index) => {
          if (!date) return <span key={index} aria-hidden="true" />;
          const count =
            date === day && selectedCount !== undefined
              ? selectedCount
              : progress?.[date];
          const label =
            count !== undefined
              ? `${count} of 10 completed`
              : progress
                ? "No brief"
                : "Progress unavailable";
          return (
            <button
              key={date}
              type="button"
              className="brief-calendar-day"
              data-complete={count === 10}
              aria-pressed={day === date}
              aria-current={date === today ? "date" : undefined}
              aria-label={`${dayFormat.format(new Date(`${date}T00:00:00Z`))}, ${label}`}
              onClick={() => onDayChange(date)}
            >
              <span className="brief-calendar-day-label" aria-hidden="true">
                <span>{Number(date.slice(-2))}</span>
                <span>{count === undefined ? "—" : `${count}/10`}</span>
              </span>
              {count !== undefined && (
                <span className="brief-calendar-meter" aria-hidden="true">
                  {Array.from({ length: 10 }, (_, segment) => (
                    <i key={segment} data-read={segment < count} />
                  ))}
                </span>
              )}
            </button>
          );
        })}
      </div>
      {archive?.error && (
        <p className="brief-calendar-error" role="status">
          {archive.error}
        </p>
      )}
    </section>
  );
}
