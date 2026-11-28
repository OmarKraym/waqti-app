import { useEffect, useState } from "react";
import { ERROR_TEXT } from "../lib/errors";
import {
  visibleSteps,
  KIND_LABEL,
  type Draft,
} from "../lib/requests";
import type { RequestItem, RequestStatus, RequestType } from "../lib/types";
import { AssignOvertimeForm, MyOvertime, TeamOvertime } from "./Overtime";
import type { RequestsData } from "../hooks/useRequests";
import { AppBar, Banner, Button, EmptyState, Icon } from "../components";

import { Inbox } from "./requests/Inbox";
import { Balances, PermissionUsage } from "./requests/Balances";
import { MyRequests } from "./requests/MyRequests";
import { NewRequestForm } from "./requests/NewRequestForm";
import { tr } from "../lib/i18n";
type Note = { kind: "success" | "warning" | "error"; text: string };
type View = "mine" | "team";
type Filter = "all" | Extract<RequestStatus, "pending" | "approved" | "rejected">;
const FILTERS: { key: Filter; label: string }[] = [
  { key: "all", label: tr("الكل", "All") },
  { key: "pending", label: tr("قيد المراجعة", "Pending") },
  { key: "approved", label: tr("مقبول", "Approved") },
  { key: "rejected", label: tr("مرفوض", "Rejected") },
];

export function Requests({ data, online, compose }: {
  data: RequestsData;
  online: boolean;
  /** Set by the today screen's shortcuts: open the form with this type (n changes on every tap). */
  compose?: { n: number; type: RequestType; draft?: Draft } | null;
}) {
  const { overview, inbox, overtime, loading, error, savedAt, reload } = data;
  const [composing, setComposing] = useState<{ type: RequestType; draft?: Draft } | null>(compose ? { type: compose.type, draft: compose.draft } : null);
  const [assigning, setAssigning] = useState(false);
  const [note, setNote] = useState<Note | null>(null);
  const [view, setView] = useState<View>("mine");
  const [filter, setFilter] = useState<Filter>("all");
  const done = (text: string, kind: "success" | "error") => { setNote({ kind, text }); reload(); };
  useEffect(() => {
    if (!compose) return;
    setNote(null);
    setAssigning(false);
    setComposing({ type: compose.type, draft: compose.draft });
    setView("mine");
  }, [compose?.n]); // eslint-disable-line react-hooks/exhaustive-deps

  if (assigning && overtime) {
    return (
      <AssignOvertimeForm
        data={overtime}
        online={online}
        onClose={() => setAssigning(false)}
        onSent={(o) => {
          setAssigning(false);
          done(tr(`كُلِّف ${o.employee.full_name}، ووصله إشعار.`, `${o.employee.full_name} was assigned and notified.`), "success");
        }}
      />
    );
  }

  if (composing && overview) {
    return (
      <NewRequestForm
        initialType={composing.type}
        initialDraft={composing.draft}
        overview={overview}
        online={online}
        onClose={() => setComposing(null)}
        onSent={(r) => {
          setComposing(null);
          setNote({ kind: "success", text: sentText(r) });
          reload();
        }}
      />
    );
  }

  // «اعتمادات الفريق» only for someone who approves requests or assigns overtime; everyone else sees his own requests only.
  const hasTeam = inbox.length > 0 || (overtime?.team.length ?? 0) > 0;
  const shown = hasTeam ? view : "mine";
  const mine = overview ? (filter === "all" ? overview.requests : overview.requests.filter((r) => r.status === filter)) : [];
  const newButton = (
    <Button variant="primary" size="sm" className="appbar__action" onClick={() => { setNote(null); setComposing({ type: "leave" }); }} disabled={!overview || !online}>
      <Icon name="plus" />{tr("طلب جديد", "New request")}
    </Button>
  );

  return (
    <>
    <AppBar title={tr("الطلبات", "Requests")} sub={tr("الإجازات والأذونات والموافقات", "Leave, permissions and approvals")} action={newButton} />
    <main className="container requests">
      {!online && <Banner kind="warning">{tr("الطلبات تحتاج اتصالًا بالإنترنت.", "Requests need an internet connection.")}</Banner>}
      {note && <Banner kind={note.kind} onClose={() => setNote(null)}>{note.text}</Banner>}

      {!overview ? (
        loading ? (
          <div className="center-block" aria-busy="true"><div className="spinner" /></div>
        ) : (
          <div className="card pad">
            <Icon name="alert" className="pad__icon" />
            <p className="u-muted">{error?.code === "network" ? tr("تحقق من اتصالك بالإنترنت.", "Check your internet connection.") : ERROR_TEXT[error?.code ?? "unknown"]}</p>
            <Button variant="primary" onClick={reload}>{tr("إعادة المحاولة", "Try again")}</Button>
          </div>
        )
      ) : (
        <>
          {savedAt !== null && (
            <p className="summary__stale">{tr("آخر تحديث ", "Last updated ")}{new Date(savedAt).toLocaleDateString("en-GB")} {new Date(savedAt).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" })} — {online ? tr("تعذّر التحديث الآن.", "Could not update now.") : tr("لا يوجد اتصال.", "No connection.")}</p>
          )}
          {hasTeam && (
            <div className="seg seg--2" role="tablist" aria-label={tr("عرض الطلبات", "Show requests")}>
              <button type="button" role="tab" aria-selected={shown === "mine"} className={`seg__btn${shown === "mine" ? " is-active" : ""}`} onClick={() => setView("mine")}>
                {tr("طلباتي", "My requests")}
              </button>
              <button type="button" role="tab" aria-selected={shown === "team"} className={`seg__btn${shown === "team" ? " is-active" : ""}`} onClick={() => setView("team")}>
                {tr("اعتمادات الفريق", "Team approvals")}
                {inbox.length > 0 && <span className="count" aria-label={tr(`${inbox.length} بانتظار موافقتك`, `${inbox.length} waiting for your approval`)}>{inbox.length}</span>}
              </button>
            </div>
          )}

          {shown === "mine" ? (
            <>
              <Balances overview={overview} />
              {overtime && <MyOvertime data={overtime} online={online} onDone={done} />}
              <PermissionUsage overview={overview} />
              {overview.requests.length > 0 && (
                <div className="filters" role="tablist" aria-label={tr("تصفية الطلبات", "Filter requests")}>
                  {FILTERS.map((f) => (
                    <button key={f.key} type="button" role="tab" aria-selected={filter === f.key}
                      className={`filter${filter === f.key ? " is-active" : ""}`} onClick={() => setFilter(f.key)}>
                      {f.label}
                    </button>
                  ))}
                </div>
              )}
              <MyRequests
                items={mine}
                filtered={filter !== "all"}
                timeZone={overview.timezone}
                online={online}
                onChanged={(text, kind) => { setNote({ kind, text }); reload(); }}
              />
            </>
          ) : (
            <>
              {inbox.length > 0 ? (
                <Inbox items={inbox} timeZone={overview.timezone} online={online} onDone={(text, kind) => { setNote({ kind, text }); reload(); }} />
              ) : (
                <EmptyState icon="inbox">{tr("لا توجد طلبات بانتظار موافقتك حاليًا.", "No requests are waiting for your approval.")}</EmptyState>
              )}
              {overtime && <TeamOvertime data={overtime} online={online} onDone={done} onAssign={() => { setNote(null); setAssigning(true); }} />}
            </>
          )}
        </>
      )}
    </main>
    </>
  );
}

function sentText(r: RequestItem): string {
  const at = visibleSteps(r.steps).find((s) => s.status === "pending");
  const who = at ? (at.kind === "hr" ? KIND_LABEL.hr : at.approver_name ?? KIND_LABEL[at.kind]) : null;
  return who ? tr(`أُرسل الطلب، وهو الآن بانتظار: ${who}.`, `Request sent; it now waits for: ${who}.`) : tr("أُرسل الطلب.", "Request sent.");
}
