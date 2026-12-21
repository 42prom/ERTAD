import Button from "./ui/Button";
import type { WorkItem } from "../api/work";

interface TaskViewProps {
  items: WorkItem[];
  ka: boolean;
  now: number;
  locked: boolean;
  t: (ge: string, en: string) => string;
  label: (value: string) => string;
  onSelect: (id: string) => void;
}

export function TaskBoardView({
  items,
  ka,
  locked,
  t,
  label,
  onSelect,
}: TaskViewProps) {
  const columns = [
    {
      key: "offered",
      heading: t("მისაღები", "Offered"),
      items: items.filter((w) => w.status === "offered"),
    },
    {
      key: "active",
      heading: t("აქტიური", "Active"),
      items: items.filter(
        (w) =>
          w.status === "open" &&
          !(w.pendingReview && w.pendingReview > 0) &&
          !(w.blockers && w.blockers > 0),
      ),
    },
    {
      key: "attention",
      heading: t("განხილვა / შეფერხება", "Review & Blocked"),
      items: items.filter(
        (w) =>
          w.status === "open" &&
          ((w.pendingReview && w.pendingReview > 0) ||
            (w.blockers && w.blockers > 0)),
      ),
    },
    {
      key: "done",
      heading: t("დასრულებული / გაუქმებული", "Closed"),
      items: items.filter((w) => ["completed", "cancelled"].includes(w.status)),
    },
  ];

  return (
    <div className="task-board-grid" aria-label={t("კანბანის დაფა", "Task board")}>
      {columns.map((col) => (
        <div key={col.key} className="task-board-column">
          <h3 className="text-sm font-semibold mb-2">
            {col.heading} ({col.items.length})
          </h3>
          <div className="space-y-2">
            {col.items.map((w) => (
              <div key={w.id} className="task-board-card">
                <div className="flex items-center justify-between gap-2 text-xs">
                  <span
                    className="status-badge"
                    data-status={w.priority === "urgent" ? "rejected" : "pending"}
                  >
                    {label(w.priority)}
                  </span>
                  <small>
                    {w.used}/{w.capacity}
                  </small>
                </div>
                <strong className="block text-sm mt-1 break-words">{w.title}</strong>
                <small className="block text-xs mt-1">{w.unitName}</small>
                <small className="block text-xs mt-1">
                  {new Date(w.deadline).toLocaleString(ka ? "ka-GE" : "en-GB", {
                    hour12: false,
                  })}
                </small>
                <div className="mt-2">
                  <Button
                    size="sm"
                    variant="secondary"
                    disabled={locked}
                    onClick={() => onSelect(w.id)}
                  >
                    {t("გახსნა", "Open")}
                  </Button>
                </div>
              </div>
            ))}
            {!col.items.length && (
              <p className="text-xs opacity-60">{t("ცარიელია", "Empty")}</p>
            )}
          </div>
        </div>
      ))}
    </div>
  );
}

export function TaskTimelineView({
  items,
  ka,
  now,
  locked,
  t,
  label,
  onSelect,
}: TaskViewProps) {
  return (
    <div
      className="task-timeline-list space-y-3"
      aria-label={t("ვადების განრიგი", "Timeline view")}
    >
      {[...items]
        .sort(
          (a, b) =>
            new Date(a.deadline).getTime() - new Date(b.deadline).getTime(),
        )
        .map((w) => {
          const dl = new Date(w.deadline).getTime();
          const isOverdue = dl <= now && ["open", "offered"].includes(w.status);
          const isSoon = !isOverdue && dl - now <= 48 * 3600_000;
          return (
            <div key={w.id} className="task-timeline-row">
              <div className="min-w-0">
                <span
                  className="status-badge"
                  data-status={
                    isOverdue ? "rejected" : isSoon ? "pending" : "approved"
                  }
                >
                  {isOverdue
                    ? t("ვადაგადაცილებული", "Overdue")
                    : isSoon
                      ? t("48 სთ-ში", "Due within 48h")
                      : label(w.status)}
                </span>
                <strong className="ml-2 break-words">{w.title}</strong>
                <p className="text-xs opacity-75 mt-1">
                  {w.unitName} · {w.used}/{w.capacity} ·{" "}
                  {new Date(w.deadline).toLocaleString(ka ? "ka-GE" : "en-GB", {
                    hour12: false,
                  })}
                </p>
              </div>
              <Button
                size="sm"
                variant="secondary"
                disabled={locked}
                onClick={() => onSelect(w.id)}
              >
                {t("გახსნა", "Open")}
              </Button>
            </div>
          );
        })}
    </div>
  );
}
