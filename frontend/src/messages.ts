// Nội dung tin để admin copy rồi tự gửi vào nhóm chat.
import type { ExternalPurchase, GroupOrder, User } from "./api";

// Nợ quá mức này thì nhắc tên riêng ở cuối tin báo quỹ.
const DEBT_WARNING = -50_000;
const TIME_ZONE = "Asia/Ho_Chi_Minh";

// 90000 -> "90.000đ"
const vnd = (value: string | number | null | undefined) =>
  `${new Intl.NumberFormat("vi-VN", { maximumFractionDigits: 0 }).format(Number(value ?? 0))}đ`;

// "Thứ Sáu, 25/12/2026"
const dayText = (date: Date, timeZone = TIME_ZONE) => {
  const weekday = new Intl.DateTimeFormat("vi-VN", { weekday: "long", timeZone }).format(date);
  const day = new Intl.DateTimeFormat("en-GB", { timeZone }).format(date);
  return `${weekday}, ${day}`;
};

// Ngày thuần "2026-12-25" được JS hiểu là nửa đêm UTC, nên đọc lại cũng theo UTC.
const isoDayText = (day: string) => dayText(new Date(day), "UTC");

const timeText = (iso: string) =>
  new Intl.DateTimeFormat("en-GB", {
    hour: "2-digit",
    minute: "2-digit",
    timeZone: TIME_ZONE,
  }).format(new Date(iso));

const groupLink = (id: string) => `${window.location.origin}/app?group=${id}`;

// Mỗi khối cách nhau 1 dòng trống; bỏ khối rỗng.
const blocks = (...parts: string[][]) =>
  parts
    .filter((lines) => lines.length > 0)
    .map((lines) => lines.join("\n"))
    .join("\n\n");

export function inviteText(group: GroupOrder): string {
  const info = [`📅 ${isoDayText(group.order_date)}`];
  if (group.deadline) info.push(`⏰ Chốt đơn lúc ${timeText(group.deadline)}`);
  if (group.note?.trim()) info.push(`📝 ${group.note.trim()}`);
  return blocks(
    [`🍜 MỞ ĐẶT MÓN: ${group.title}`],
    info,
    ["👉 Mọi người vào đặt món nhé:", groupLink(group.id)],
  );
}

export function closedText(group: GroupOrder): string {
  const count = (group.orders ?? []).filter((o) => o.status !== "cancelled").length;
  const runners = group.runners ?? [];
  return blocks(
    [`✅ ĐÃ CHỐT ĐƠN: ${group.title}`],
    [
      `📅 ${isoDayText(group.order_date)}`,
      `🧾 ${count} đơn`,
      `💵 Tổng: ${vnd(group.total_amount)}`,
    ],
    runners.length
      ? ["🎲 Người đi lấy đồ:", ...runners.map((u) => `• @${u.name}`), "Nhớ đi lấy hàng giúp cả nhà nhé 🙏"]
      : [],
    ["👉 Xem chi tiết:", groupLink(group.id)],
  );
}

export function externalPurchaseText(purchase: ExternalPurchase): string {
  return blocks(
    [`💸 CHIA TIỀN: ${purchase.description}`],
    [`📅 ${isoDayText(purchase.purchase_date)}`, `💵 Tổng: ${vnd(purchase.total_amount)}`],
    [
      `👥 Mỗi người (${purchase.eaters.length}):`,
      ...purchase.eaters.map((e) => `• ${e.name || "?"}: ${vnd(e.amount)}`),
    ],
  );
}

export function balanceReportText(users: User[], now = new Date()): string {
  const active = users
    .filter((u) => u.active)
    .sort((a, b) => a.name.localeCompare(b.name, "vi"));
  const negative = active.filter((u) => Number(u.balance) < 0);
  const positive = active.filter((u) => Number(u.balance) >= 0);
  const overdue = active.filter((u) => Number(u.balance) < DEBT_WARNING);
  const line = (u: User) => {
    const interest = Number(u.interest_debt ?? 0) > 0 ? ` (lãi ${vnd(u.interest_debt)})` : "";
    return `• ${u.name}: ${vnd(u.balance)}${interest}`;
  };
  return blocks(
    ["💰 SỐ DƯ QUỸ ĂN SÁNG", `📅 ${dayText(now)}`],
    negative.length ? [`🔴 Đang âm (${negative.length}):`, ...negative.map(line)] : [],
    positive.length ? [`🟢 Không âm (${positive.length}):`, ...positive.map(line)] : [],
    negative.length
      ? ["🙏 Ace âm tiền nhớ donate quỹ để tránh gián đoạn việc ăn uống nhé."]
      : [],
    overdue.length
      ? ["⚠️ Không donate sớm thì nhịn nhé:", ...overdue.map((u) => `• @${u.name}`)]
      : [],
  );
}
