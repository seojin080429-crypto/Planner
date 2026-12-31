// 애플 캘린더 구독용 .ics. 주소: /functions/v1/ics?t=<토큰>
// 토큰이 맞을 때만 그 계정의 일정 제목·날짜·시간을 읽기 전용으로 내준다.
import { createClient } from "npm:@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

const p = (n: number) => String(n).padStart(2, "0");
// 한국 시간(UTC+9, 서머타임 없음) 날짜+분 → UTC 문자열
function utc(d: string, min: number) {
  const [y, m, day] = d.split("-").map(Number);
  const t = new Date(Date.UTC(y, m - 1, day, 0, min) - 9 * 3600e3);
  return `${t.getUTCFullYear()}${p(t.getUTCMonth() + 1)}${p(t.getUTCDate())}T${p(t.getUTCHours())}${p(t.getUTCMinutes())}00Z`;
}
const ymd = (d: string) => d.replaceAll("-", "");
function next(d: string) {
  const [y, m, day] = d.split("-").map(Number);
  const t = new Date(Date.UTC(y, m - 1, day + 1));
  return `${t.getUTCFullYear()}${p(t.getUTCMonth() + 1)}${p(t.getUTCDate())}`;
}
const esc = (s: string) => s.replace(/\\/g, "\\\\").replace(/;/g, "\;").replace(/,/g, "\\,").replace(/\r?\n/g, "\\n");
// 한 줄 75바이트 넘으면 접는다
function fold(line: string) {
  const enc = new TextEncoder(); const out: string[] = []; let cur = ""; let n = 0;
  for (const ch of line) { const b = enc.encode(ch).length; if (n + b > 73) { out.push(cur); cur = " "; n = 1; } cur += ch; n += b; }
  out.push(cur); return out.join("\r\n");
}
const D = /^\d{4}-\d{2}-\d{2}$/;

Deno.serve(async (req) => {
  const tok = new URL(req.url).searchParams.get("t") ?? "";
  if (!/^[0-9a-f]{48}$/.test(tok)) return new Response("not found", { status: 404 });
  const { data, error } = await db.rpc("feed_events", { tok });
  if (error) return new Response("error", { status: 500 });
  if (!data || !data.length) {
    // 토큰이 없거나 끊긴 주소인지 확인
    const { count } = await db.from("feed_tokens").select("user_id", { count: "exact", head: true }).eq("token", tok);
    if (!count) return new Response("not found", { status: 404 });
  }
  const now = new Date().toISOString().replace(/[-:]/g, "").slice(0, 15) + "Z";
  const L = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//planner//ko", "CALSCALE:GREGORIAN", "METHOD:PUBLISH",
    "X-WR-CALNAME:플래너", "X-WR-TIMEZONE:Asia/Seoul", "REFRESH-INTERVAL;VALUE=DURATION:PT1H", "X-PUBLISHED-TTL:PT1H"];
  for (const e of data ?? []) {
    if (!D.test(e.a) || !D.test(e.b ?? e.a)) continue;
    const b = e.b ?? e.a;
    L.push("BEGIN:VEVENT", `UID:${e.id}@planner`, `DTSTAMP:${now}`, `SEQUENCE:${Number(e.v) || 0}`);
    if (e.all || typeof e.s !== "number" || typeof e.e !== "number") L.push(`DTSTART;VALUE=DATE:${ymd(e.a)}`, `DTEND;VALUE=DATE:${next(b)}`);
    else L.push(`DTSTART:${utc(e.a, e.s)}`, `DTEND:${utc(b, Math.max(e.e, e.a === b ? e.s + 1 : 0))}`);
    L.push(fold(`SUMMARY:${esc(String(e.t ?? "").slice(0, 200))}`), "END:VEVENT");
  }
  L.push("END:VCALENDAR");
  return new Response(L.join("\r\n") + "\r\n", {
    headers: { "Content-Type": "text/calendar; charset=utf-8", "Cache-Control": "private, max-age=300", "Content-Disposition": 'inline; filename="planner.ics"' },
  });
});
