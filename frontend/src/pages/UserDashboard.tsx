import { CaretDown, CaretUp } from "@phosphor-icons/react";
import { useEffect, useMemo, useState } from "react";
import { useSearchParams } from "react-router-dom";
import {
  api,
  formatVND,
  type FundTransaction,
  type GroupOrder,
  type GroupOrderDetail,
  type InterestStatus,
  type MenuItem,
  type Order,
} from "../api";
import { useAuth } from "../auth";
import { BrowserPushSettings } from "../BrowserPushSettings";
import { Header, Money, Spinner, StatusBadge } from "../components";
import { useTabParam } from "../hooks";
import {
  categoryIcon,
  FoodThumb,
  GROUP_ORDER,
  lineKey,
  menuGroup,
  parseKey,
  type MenuGroup,
} from "../menu";

type Tab = "order" | "orders" | "fund";

const PAGE_SIZE = 24;

// ---- Helper ngày giờ cho màn 1 (hiển thị tiếng Việt) ----
// "2026-07-11" -> "Thứ sáu, 11/07" (thêm T00:00:00 để parse theo giờ local, không lệch múi giờ)
function formatDateVN(isoDate: string): string {
  const s = new Date(`${isoDate}T00:00:00`).toLocaleDateString("vi-VN", {
    weekday: "long",
    day: "2-digit",
    month: "2-digit",
  });
  return s.charAt(0).toUpperCase() + s.slice(1);
}
// Ngày hôm nay dạng YYYY-MM-DD theo giờ LOCAL (en-CA cho đúng format; toISOString là UTC sẽ lệch)
function todayISO(): string {
  return new Date().toLocaleDateString("en-CA");
}
function greetingByHour(): string {
  const h = new Date().getHours();
  if (h < 11) return "Chào buổi sáng";
  if (h < 14) return "Chào buổi trưa";
  if (h < 18) return "Chào buổi chiều";
  return "Chào buổi tối";
}
function formatTimeVN(iso: string): string {
  return new Date(iso).toLocaleTimeString("vi-VN", { hour: "2-digit", minute: "2-digit" });
}

const NAV_ITEMS: [Tab, string, string][] = [
  ["order", "🥢", "Đặt theo đợt"],
  ["orders", "📋", "Đơn của tôi"],
  ["fund", "💰", "Quỹ của tôi"],
];
const USER_TAB_KEYS = NAV_ITEMS.map(([key]) => key);

export default function UserDashboard() {
  // Tab lưu trong ?tab=… (F5 giữ nguyên); xoá ?group khi rời tab Đặt theo đợt.
  // Bấm logo header: navigate("/app") không kèm query -> tab tự về "order", khỏi cần event.
  const [tab, setTab] = useTabParam<Tab>(USER_TAB_KEYS, "order", ["group"]);
  return (
    <>
      <Header subtitle="Khu vực người dùng" />
      {/* Sidebar chiếm 1 cột nên container luôn dùng bản rộng */}
      <div className="container wide">
        <div className="dash-layout">
          <aside className="side-col">
            <div className="side-nav">
              {NAV_ITEMS.map(([key, icon, label]) => (
                <button
                  key={key}
                  className={`side-nav-item ${tab === key ? "active" : ""}`}
                  onClick={() => setTab(key)}
                >
                  <span className="side-nav-ic">{icon}</span>
                  {label}
                </button>
              ))}
            </div>
            <BrowserPushSettings />
          </aside>
          <main className="dash-content" key={tab}>
            {tab === "order" && (
              <GroupOrdersTab onPlaced={() => setTab("orders")} onViewFund={() => setTab("fund")} />
            )}
            {tab === "orders" && <MyOrdersTab />}
            {tab === "fund" && <FundTab />}
          </main>
        </div>
      </div>
    </>
  );
}

// ---------- Danh sách đợt + đặt món ----------
function GroupOrdersTab({ onPlaced, onViewFund }: { onPlaced: () => void; onViewFund: () => void }) {
  const { user, refresh } = useAuth();
  const [searchParams, setSearchParams] = useSearchParams();
  const [groups, setGroups] = useState<GroupOrder[]>([]);
  // Deep-link: ?group=<id> mở thẳng form đặt của đợt đó (F5 vẫn giữ màn đặt món).
  const selected = searchParams.get("group");
  const [loading, setLoading] = useState(true);
  // Số dư đang refresh -> hiện skeleton thay vì số cũ/0đ gây hiểu nhầm
  const [balLoading, setBalLoading] = useState(true);

  useEffect(() => {
    api.openGroupOrders().then((r) => setGroups(r.data)).finally(() => setLoading(false));
    refresh().finally(() => setBalLoading(false)); // cập nhật số dư quỹ mới nhất cho welcome bar
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const openGroup = (id: string) =>
    setSearchParams((prev) => {
      const sp = new URLSearchParams(prev);
      sp.set("group", id);
      return sp;
    });

  const back = () =>
    setSearchParams(
      (prev) => {
        const sp = new URLSearchParams(prev);
        sp.delete("group");
        return sp;
      },
      { replace: true }
    );

  if (selected) return <OrderForm groupId={selected} onBack={back} onPlaced={onPlaced} />;

  const balance = parseFloat(user?.balance || "0");

  const welcome = (
    <div className="welcome-bar">
      <div className="welcome-left">
        <h2 className="welcome-title">
          {greetingByHour()}, {user?.name}! <span className="wave">👋</span>
        </h2>
        <p className="welcome-date">
          Hôm nay là {formatDateVN(todayISO())}. Mời hốc trưởng chọn đợt bên dưới để đặt món nhé.
        </p>
      </div>
      <button className="balance-pill" onClick={onViewFund} title="Xem quỹ của tôi">
        <span className="balance-pill-ic">👛</span>
        <span>
          <span className="balance-pill-label">Số dư quỹ</span>
          {balLoading ? (
            <span className="skeleton skeleton-balance" />
          ) : (
            <strong className={`balance-pill-value ${balance < 0 ? "neg" : ""}`}>
              {formatVND(user?.balance || "0")}
            </strong>
          )}
        </span>
      </button>
    </div>
  );

  if (loading)
    return (
      <>
        {welcome}
        <Spinner />
      </>
    );

  if (groups.length === 0)
    return (
      <>
        {welcome}
        <div className="card empty-state">
          <div className="empty-ic">🍳</div>
          <strong>Chưa có đợt đặt nào đang mở</strong>
          <span className="small muted">
            Admin sẽ mở đợt trước giờ ăn — hốc trưởng quay lại sau nhé!
          </span>
        </div>
      </>
    );

  return (
    <>
      {welcome}
      <div className="batch-list">
        {groups.map((g) => (
          <div key={g.id} className="card batch-card">
            <div className="batch-status">
              <span className="live-dot" /> Đang mở
            </div>
            <div className="batch-head">
              <div className="icon-circle">{categoryIcon(g.category?.name)}</div>
              <div>
                <h2 className="batch-title">{g.title}</h2>
                <div className="row wrap" style={{ gap: 8 }}>
                  {g.category && <span className="badge admin">{g.category.name}</span>}
                  {g.order_date === todayISO() && <span className="badge confirmed">Hôm nay</span>}
                  <span className="small muted">📅 {formatDateVN(g.order_date)}</span>
                </div>
              </div>
            </div>
            <div className="divider" />
            {g.deadline && (
              <p className="small muted batch-note">⏰ Chốt đơn lúc {formatTimeVN(g.deadline)}</p>
            )}
            {g.note && <p className="small muted batch-note">📌 {g.note}</p>}
            <button className="cta" onClick={() => openGroup(g.id)}>
              🧺 Đặt món cho đợt này
            </button>
          </div>
        ))}
      </div>
    </>
  );
}

// ---------- Form đặt món trong 1 đợt ----------
function OrderForm({
  groupId,
  onBack,
  onPlaced,
}: {
  groupId: string;
  onBack: () => void;
  onPlaced: () => void;
}) {
  const [detail, setDetail] = useState<GroupOrderDetail | null>(null);
  // key = lineKey(menu_item_id, size_id?) → số lượng.
  const [cart, setCart] = useState<Record<string, number>>({});
  const [itemNotes, setItemNotes] = useState<Record<string, string>>({});
  const [note, setNote] = useState("");
  const [msg, setMsg] = useState<{ type: "error" | "success"; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  // Bộ lọc / tìm / phân trang (client-side — không tăng call API)
  const [group, setGroup] = useState<MenuGroup | "all">("all");
  const [q, setQ] = useState("");
  const [page, setPage] = useState(1);

  useEffect(() => {
    api.groupOrder(groupId).then((r) => {
      setDetail(r.data);
      if (r.data.my_order) {
        const c: Record<string, number> = {};
        const n: Record<string, string> = {};
        r.data.my_order.items.forEach((it) => {
          const key = lineKey(it.menu_item_id, it.menu_item_size_id);
          c[key] = it.quantity;
          if (it.note) n[key] = it.note;
        });
        setCart(c);
        setItemNotes(n);
        setNote(r.data.my_order.note || "");
      }
    });
  }, [groupId]);

  const setQty = (id: string, delta: number) =>
    setCart((c) => {
      const nextQ = (c[id] || 0) + delta;
      const next = { ...c };
      if (nextQ <= 0) delete next[id];
      else next[id] = nextQ;
      return next;
    });

  const items = detail?.menu_items ?? [];

  // Món + size (nếu có) tương ứng 1 dòng giỏ.
  const resolveLine = (key: string) => {
    const { menu_item_id, size_id } = parseKey(key);
    const m = items.find((x) => x.id === menu_item_id);
    const size = size_id ? m?.sizes?.find((s) => s.id === size_id) : undefined;
    return { m, size };
  };
  const linePrice = (key: string) => {
    const { m, size } = resolveLine(key);
    return parseFloat(size?.price ?? m?.price ?? "0");
  };

  // Các nhóm có món (§6.2 hướng A: nhóm suy ra client-side trong 1 danh mục)
  const groupsPresent = useMemo(() => {
    const set = new Set(items.map(menuGroup));
    return GROUP_ORDER.filter((g) => set.has(g));
  }, [items]);

  // Lọc theo nhóm + từ khoá
  const filtered = useMemo(() => {
    const kw = q.trim().toLowerCase();
    return items.filter(
      (m) =>
        (group === "all" || menuGroup(m) === group) &&
        (kw === "" || m.name.toLowerCase().includes(kw))
    );
  }, [items, group, q]);

  const totalPages = Math.max(1, Math.ceil(filtered.length / PAGE_SIZE));
  const curPage = Math.min(page, totalPages);
  const pageItems = filtered.slice((curPage - 1) * PAGE_SIZE, curPage * PAGE_SIZE);

  const total = useMemo(
    () =>
      Object.entries(cart).reduce((sum, [key, qty]) => sum + qty * linePrice(key), 0),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [cart, items]
  );
  // `?? []`: FE có thể deploy trước BE nên response cũ chưa có top_items
  const quickPicks = (detail?.top_items ?? []).flatMap((t) => {
    const key = lineKey(t.menu_item_id, t.menu_item_size_id);
    const { m, size } = resolveLine(key);
    return m ? [{ key, m, size }] : [];
  });
  const cartCount = Object.values(cart).reduce((a, b) => a + b, 0);

  if (!detail) return <Spinner />;

  const closed = detail.group_order.status !== "open";

  const resetFilter = (g: MenuGroup | "all") => {
    setGroup(g);
    setPage(1);
  };

  const submit = async () => {
    setMsg(null);
    const payloadItems = Object.entries(cart).map(([key, quantity]) => {
      const { menu_item_id, size_id } = parseKey(key);
      return {
        menu_item_id,
        size_id,
        quantity,
        note: itemNotes[key]?.trim() || undefined,
      };
    });
    if (payloadItems.length === 0) {
      setMsg({ type: "error", text: "Hãy chọn ít nhất 1 món" });
      return;
    }
    setBusy(true);
    try {
      await api.orderInGroup(groupId, { note, items: payloadItems });
      setMsg({ type: "success", text: "Đặt món thành công!" });
      setTimeout(onPlaced, 600);
    } catch (e: any) {
      setMsg({ type: "error", text: e.message || "Đặt món thất bại" });
    } finally {
      setBusy(false);
    }
  };

  return (
    <div>
      <button className="ghost mb" onClick={onBack}>
        ← Quay lại danh sách đặt
      </button>
      <div className="row between wrap mb">
        <h2 style={{ margin: 0 }}>
          {detail.group_order.title}{" "}
          {detail.group_order.category && (
            <span className="badge admin">{detail.group_order.category.name}</span>
          )}
        </h2>
        <span className="small muted">📅 {detail.group_order.order_date}</span>
      </div>

      {closed && <div className="alert error">Đợt này đã đóng, không thể đặt thêm.</div>}

      <div className="order-layout">
        {/* -------- Chọn món -------- */}
        <div className="card">
          <div className="row between wrap mb">
            <h2 style={{ margin: 0 }}>Chọn món</h2>
            <input
              className="search-box"
              value={q}
              onChange={(e) => {
                setQ(e.target.value);
                setPage(1);
              }}
              placeholder="🔍 Tìm món…"
            />
          </div>

          {quickPicks.length > 0 && (
            <section className="quick-picks" aria-labelledby="quick-picks-title">
              <h3 id="quick-picks-title">
                ⚡ Chọn nhanh <span className="small muted">· bạn hay ăn trong 60 ngày qua</span>
              </h3>
              <div className="quick-picks-grid">
                {quickPicks.map(({ key, m, size }) => {
                  const qty = cart[key] || 0;
                  const name = size ? `${m.name} · ${size.name}` : m.name;
                  return (
                    <div key={key} className={`quick-pick ${qty > 0 ? "selected" : ""}`}>
                      <FoodThumb item={m} size={56} radius={8} />
                      <div className="quick-pick-info">
                        <div className="quick-pick-name" title={name}>
                          {name}
                        </div>
                        <div className="row between wrap" style={{ gap: 4 }}>
                          <span className="food-price">{formatVND(linePrice(key))}</span>
                          <div className="qty">
                            <button
                              onClick={() => setQty(key, -1)}
                              disabled={qty === 0 || closed}
                              aria-label={`Bớt ${name}`}
                            >
                              −
                            </button>
                            <span>{qty}</span>
                            <button
                              onClick={() => setQty(key, 1)}
                              disabled={closed}
                              aria-label={`Thêm ${name}`}
                            >
                              +
                            </button>
                          </div>
                        </div>
                      </div>
                    </div>
                  );
                })}
              </div>
            </section>
          )}

          <div className="filter-tabs">
            <button
              className={`chip ${group === "all" ? "active" : ""}`}
              onClick={() => resetFilter("all")}
            >
              Tất cả
            </button>
            {groupsPresent.map((g) => (
              <button
                key={g}
                className={`chip ${group === g ? "active" : ""}`}
                onClick={() => resetFilter(g)}
              >
                {g}
              </button>
            ))}
          </div>

          {filtered.length === 0 ? (
            <p className="muted mt">Không tìm thấy món phù hợp.</p>
          ) : (
            <div className="menu-grid">
              {pageItems.map((m) => {
                const sizes = m.sizes ?? [];
                const hasSizes = sizes.length > 0;
                const cardQty = hasSizes
                  ? sizes.reduce((s, sz) => s + (cart[lineKey(m.id, sz.id)] || 0), 0)
                  : cart[m.id] || 0;
                const minPrice = hasSizes
                  ? Math.min(...sizes.map((s) => parseFloat(s.price)))
                  : parseFloat(m.price);
                return (
                  <div key={m.id} className={`food-card ${cardQty > 0 ? "selected" : ""}`}>
                    <FoodThumb item={m} size={124} radius={10} />
                    <div className="food-name" title={m.name}>
                      {m.name}
                    </div>
                    {hasSizes ? (
                      <>
                        <div className="food-price">từ {formatVND(minPrice)}</div>
                        <div className="grid" style={{ gap: 6, width: "100%" }}>
                          {sizes.map((sz) => {
                            const k = lineKey(m.id, sz.id);
                            const q = cart[k] || 0;
                            return (
                              <div key={sz.id} className="row between" style={{ gap: 6 }}>
                                <span className="small">
                                  {sz.name} · {formatVND(sz.price)}
                                </span>
                                <div className="qty">
                                  <button onClick={() => setQty(k, -1)} disabled={q === 0 || closed}>
                                    −
                                  </button>
                                  <span>{q}</span>
                                  <button onClick={() => setQty(k, 1)} disabled={closed}>
                                    +
                                  </button>
                                </div>
                              </div>
                            );
                          })}
                        </div>
                      </>
                    ) : (
                      <>
                        <div className="food-price">{formatVND(m.price)}</div>
                        <div className="qty">
                          <button
                            onClick={() => setQty(m.id, -1)}
                            disabled={cardQty === 0 || closed}
                          >
                            −
                          </button>
                          <span>{cardQty}</span>
                          <button onClick={() => setQty(m.id, 1)} disabled={closed}>
                            +
                          </button>
                        </div>
                      </>
                    )}
                  </div>
                );
              })}
            </div>
          )}

          {totalPages > 1 && (
            <div className="pager">
              <button
                className="pager-btn"
                onClick={() => setPage((p) => Math.max(1, p - 1))}
                disabled={curPage === 1}
              >
                ‹
              </button>
              {Array.from({ length: totalPages }, (_, i) => i + 1).map((p) => (
                <button
                  key={p}
                  className={`pager-btn ${p === curPage ? "active" : ""}`}
                  onClick={() => setPage(p)}
                >
                  {p}
                </button>
              ))}
              <button
                className="pager-btn"
                onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
                disabled={curPage === totalPages}
              >
                ›
              </button>
            </div>
          )}
        </div>

        {/* -------- Giỏ đặt -------- */}
        <div className="card cart-panel">
          <h2>Giỏ đặt</h2>
          {msg && <div className={`alert ${msg.type}`}>{msg.text}</div>}
          <p className="small muted">
            {detail.my_order
              ? `Bạn đã đặt ${cartCount} món — sửa lại sẽ thay thế đơn cũ.`
              : `Bạn đã chọn ${cartCount} món.`}
          </p>

          {cartCount === 0 ? (
            <div className="cart-empty">
              <div className="cart-empty-ic">🧺</div>
              <strong>Chưa có món nào</strong>
              <span className="small muted">Hãy chọn món bên trái để thêm vào giỏ.</span>
            </div>
          ) : (
            <div className="grid" style={{ gap: 10 }}>
              {Object.entries(cart).map(([key, qty]) => {
                const { m, size } = resolveLine(key);
                if (!m) return null;
                return (
                  <div key={key} className="cart-line">
                    <div className="row between">
                      <span>
                        <strong>{m.name}</strong>
                        {size && <span className="muted small"> · {size.name}</span>}{" "}
                        <span className="muted small">×{qty}</span>
                      </span>
                      <span>{formatVND(linePrice(key) * qty)}</span>
                    </div>
                    <textarea
                      className="mt"
                      rows={2}
                      style={{ fontSize: 13, padding: "6px 10px" }}
                      value={itemNotes[key] || ""}
                      onChange={(e) => setItemNotes((n) => ({ ...n, [key]: e.target.value }))}
                      placeholder="Ghi chú món này (vd: ít cay, không hành…)"
                      disabled={closed}
                    />
                  </div>
                );
              })}
            </div>
          )}

          <div className="field mt">
            <label>Ghi chú chung (tùy chọn)</label>
            <textarea
              rows={3}
              value={note}
              onChange={(e) => setNote(e.target.value)}
              placeholder="Ghi chú cho cả đơn, vd: giao trước 8h…"
              disabled={closed}
            />
          </div>

          <div className="row between mt">
            <strong>Tổng cộng</strong>
            <strong style={{ fontSize: 18, color: "var(--primary-text)" }}>{formatVND(total)}</strong>
          </div>
          <button className="cta mt" onClick={submit} disabled={busy || closed}>
            {busy ? "Đang gửi…" : detail.my_order ? "Cập nhật đơn" : "Đặt món"}
          </button>
        </div>
      </div>
    </div>
  );
}

// ---------- Đơn của tôi ----------
function MyOrdersTab() {
  const [orders, setOrders] = useState<Order[]>([]);
  const [loading, setLoading] = useState(true);
  const [page, setPage] = useState(1);
  // total + status_counts do BE đếm trên TOÀN BỘ đơn (trang hiện tại không đủ để đếm)
  const [meta, setMeta] = useState({
    total_pages: 1,
    total: 0,
    status_counts: {} as Record<string, number>,
  });
  // Map menu_item_id -> ảnh (order_item không lưu ảnh) — fetch menu 1 lần cho tab này.
  const [imgMap, setImgMap] = useState<Record<string, MenuItem>>({});
  // Đơn đang mở rộng danh sách món — mặc định card chỉ hiện tối đa 2 món đầu
  const [expanded, setExpanded] = useState<Set<string>>(new Set());

  const handleToggleExpand = (id: string) =>
    setExpanded((s) => {
      const next = new Set(s);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  const load = () => {
    setLoading(true);
    api
      .myOrders(page)
      .then((r) => {
        setOrders(r.data);
        setMeta({ total_pages: r.total_pages, total: r.total, status_counts: r.status_counts });
      })
      .finally(() => setLoading(false));
  };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  useEffect(load, [page]);

  useEffect(() => {
    api.menu().then((r) => {
      const map: Record<string, MenuItem> = {};
      r.data.forEach((m) => (map[m.id] = m));
      setImgMap(map);
    });
  }, []);

  const cancel = async (id: string) => {
    if (!confirm("Hủy đơn này?")) return;
    await api.cancelOrder(id);
    load();
  };

  if (loading) return <Spinner />;
  if (meta.total === 0)
    return (
      <div className="card empty-state">
        <div className="empty-ic">🧾</div>
        <strong>Bạn chưa có đơn nào</strong>
        <span className="small muted">Đặt món ở tab "Đặt theo đợt" là đơn sẽ hiện ở đây.</span>
      </div>
    );

  const pendingCount = meta.status_counts["pending"] || 0;
  const cancelledCount = meta.status_counts["cancelled"] || 0;

  return (
    <div className="orders-list">
      {orders.map((o) => {
        // Đơn >=3 món: mặc định chỉ hiện 2 món đầu, bấm caret mới xổ phần còn lại
        const canExpand = o.items.length >= 3;
        const isExpanded = expanded.has(o.id);
        const visibleItems = canExpand && !isExpanded ? o.items.slice(0, 2) : o.items;
        return (
          <div key={o.id} className={`card order-card status-${o.status}`}>
            <div className="order-head">
              <div className="icon-circle sm">{categoryIcon(o.group_order?.category?.name)}</div>
              {/* Header tách 3 dòng: title / badge / thứ ngày */}
              <div className="order-head-info" style={{ flex: 1, minWidth: 0 }}>
                <strong>{o.group_order?.title || o.order_date}</strong>
                <div className="row wrap" style={{ gap: 8 }}>
                  <StatusBadge status={o.status} />
                  {o.group_order?.category && (
                    <span className="badge admin">{o.group_order.category.name}</span>
                  )}
                </div>
                <div className="small muted">📅 {formatDateVN(o.order_date)}</div>
              </div>
              <div className="row">
                <strong className="order-total">{formatVND(o.total_amount)}</strong>
                {o.status === "pending" && (
                  <button className="secondary danger-outline small" onClick={() => cancel(o.id)}>
                    Hủy
                  </button>
                )}
              </div>
            </div>

            <div className="divider" />

            <div className="grid order-items" style={{ gap: 12 }}>
              {visibleItems.map((it) => {
                const mi = imgMap[it.menu_item_id];
                return (
                  <div key={it.id} className="order-line">
                    {mi ? (
                      <FoodThumb item={mi} size={44} radius={8} />
                    ) : (
                      <div className="food-thumb placeholder" style={{ width: 44, height: 44, fontSize: 20 }}>
                        🍽️
                      </div>
                    )}
                    <div style={{ flex: 1 }}>
                      <div>{it.item_name}</div>
                      {it.note && (
                        <div className="small" style={{ color: "var(--primary-text)" }}>
                          ↳ {it.note}
                        </div>
                      )}
                    </div>
                    <span className="muted" style={{ minWidth: 40, textAlign: "center" }}>
                      ×{it.quantity}
                    </span>
                    <strong style={{ minWidth: 90, textAlign: "right" }}>{formatVND(it.subtotal)}</strong>
                  </div>
                );
              })}
            </div>
            {o.note && <div className="small muted mt">Ghi chú chung: {o.note}</div>}

            {canExpand && (
              <button
                className="order-collapse-btn"
                onClick={() => handleToggleExpand(o.id)}
                aria-label={isExpanded ? "Thu gọn danh sách món" : `Xem thêm ${o.items.length - 2} món`}
              >
                {isExpanded ? <CaretUp size={16} /> : <CaretDown size={16} />}
              </button>
            )}
          </div>
        );
      })}
      {meta.total_pages > 1 && (
        <div className="orders-pager row between">
          <button
            className="secondary small"
            disabled={page <= 1}
            onClick={() => setPage((p) => p - 1)}
          >
            ← Trước
          </button>
          <span className="small muted">
            Trang {page}/{meta.total_pages}
          </span>
          <button
            className="secondary small"
            disabled={page >= meta.total_pages}
            onClick={() => setPage((p) => p + 1)}
          >
            Sau →
          </button>
        </div>
      )}
      {/* Tổng kết để cuối như footer — card đơn nằm sát đầu trang giống các màn khác */}
      <div className="orders-summary small muted">
        Tổng {meta.total} đơn
        {pendingCount > 0 ? ` · ${pendingCount} đơn đang chờ chốt` : ""}
        {cancelledCount > 0 ? ` · ${cancelledCount} đơn đã hủy` : ""}
      </div>
    </div>
  );
}

// ---------- Quỹ của tôi ----------
function FundTab() {
  const { user, refresh } = useAuth();
  const [txs, setTxs] = useState<FundTransaction[]>([]);
  const [balance, setBalance] = useState<string>(user?.balance || "0");
  const [interest, setInterest] = useState<InterestStatus | null>(null);
  const [loading, setLoading] = useState(true);
  const [page, setPage] = useState(1);
  const [txMeta, setTxMeta] = useState({ total_pages: 1, total: 0 });
  // Tổng vào/ra do BE tính trên TOÀN lịch sử — không cộng từ 1 trang được
  const [totals, setTotals] = useState({ total_in: "0", total_out: "0" });

  // Số dư + nợ lãi chỉ cần lấy 1 lần, không đổi theo trang giao dịch
  useEffect(() => {
    Promise.all([api.balance(), api.myInterest()]).then(([b, i]) => {
      setBalance(b.balance);
      setInterest(i.data);
    });
    refresh();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    setLoading(true);
    api
      .myTransactions(page)
      .then((r) => {
        setTxs(r.data);
        setTxMeta({ total_pages: r.total_pages, total: r.total });
        setTotals({ total_in: r.total_in, total_out: r.total_out });
      })
      .finally(() => setLoading(false));
  }, [page]);

  const typeLabel: Record<string, string> = {
    deposit: "Nạp quỹ",
    order: "Trừ đơn",
    adjustment: "Điều chỉnh",
  };
  // badge class theo loại giao dịch
  const typeBadge: Record<string, string> = {
    deposit: "confirmed",
    order: "cancelled",
    adjustment: "admin",
  };

  const bal = parseFloat(balance);
  const totalIn = parseFloat(totals.total_in);
  const totalOut = parseFloat(totals.total_out);

  return (
    <div className="fund-layout">
      <div className="fund-hero">
        <div className="fund-hero-main">
          <div className="icon-circle">👛</div>
          <div>
            <p className="label" style={{ margin: 0 }}>
              Số dư quỹ hiện tại
            </p>
            <div className={`balance-value ${bal < 0 ? "neg" : ""}`}>{formatVND(balance)}</div>
          </div>
        </div>
        <div className="fund-hero-stats">
          <div className="fund-stat">
            <span className="small muted">Tổng đã nạp</span>
            {loading ? (
              <span className="skeleton skeleton-balance" />
            ) : (
              <strong className="up">+{formatVND(totalIn)}</strong>
            )}
          </div>
          <div className="fund-stat">
            <span className="small muted">Tổng đã chi</span>
            {loading ? (
              <span className="skeleton skeleton-balance" />
            ) : totalOut < 0 ? (
              <strong className="down">−{formatVND(Math.abs(totalOut))}</strong>
            ) : (
              <strong className="muted">{formatVND(0)}</strong>
            )}
          </div>
        </div>
      </div>

      {interest &&
        (parseFloat(interest.total_owed) > 0 ? (
          <div className="card" style={{ borderLeft: "4px solid var(--danger)" }}>
            <div className="row between wrap" style={{ alignItems: "flex-start", gap: 12 }}>
              <div>
                <h2 style={{ margin: 0, color: "var(--danger)" }}>😰 Bạn đang nợ quỹ</h2>
                <div className="balance-value neg" style={{ marginTop: 4 }}>
                  −{formatVND(interest.total_owed)}
                </div>
              </div>
              <div className="fund-hero-stats">
                <div className="fund-stat">
                  <span className="small muted">Nợ gốc (âm quỹ)</span>
                  <strong className="down">−{formatVND(interest.principal_debt)}</strong>
                </div>
                <div className="fund-stat">
                  <span className="small muted">Nợ lãi</span>
                  <strong className="down">−{formatVND(interest.interest_debt)}</strong>
                </div>
              </div>
            </div>
            <p className="small muted mt" style={{ marginBottom: 0 }}>
              Mỗi ngày còn nợ là bị cộng thêm <b>~{formatVND(interest.estimated_daily_interest)}</b>{" "}
              tiền lãi (lãi suất 20%/năm, phần còn lại là phí dịch vụ). Nạp quỹ sẽ trừ hết nợ lãi trước 👉
              donate sớm kẻo <b>lãi mẹ đẻ lãi con</b> 😈
            </p>
          </div>
        ) : (
          <div className="card" style={{ borderLeft: "4px solid var(--success, #16a34a)" }}>
            <div className="empty-state">
              <div className="empty-ic">🎉</div>
              <strong>Chúc mừng! Bạn không nợ quỹ đồng nào</strong>
              <span className="small muted">
                {parseFloat(interest.balance) > 0
                  ? "Số dư đang dương, cứ thế phát huy — ăn sáng thả ga 🍜"
                  : "Sạch nợ, không dính tí lãi nào. Giữ phong độ nhé 💪"}
              </span>
            </div>
          </div>
        ))}

      <div className="card">
        <h2>Lịch sử giao dịch</h2>
        {loading ? (
          <Spinner />
        ) : txMeta.total === 0 ? (
          <div className="empty-state">
            <div className="empty-ic">🧾</div>
            <strong>Chưa có giao dịch nào</strong>
            <span className="small muted">Khi admin nạp quỹ hoặc chốt đơn sẽ hiện ở đây.</span>
          </div>
        ) : (
          <table>
            <thead>
              <tr>
                <th>Thời gian</th>
                <th>Loại</th>
                <th>Diễn giải</th>
                <th style={{ textAlign: "right" }}>Số tiền</th>
                <th style={{ textAlign: "right" }}>Số dư sau</th>
              </tr>
            </thead>
            <tbody>
              {txs.map((t) => {
                const up = parseFloat(t.amount) >= 0;
                return (
                  <tr key={t.id}>
                    <td className="small muted">
                      <span className="row" style={{ gap: 8 }}>
                        <span className={`tx-arrow ${up ? "up" : "down"}`}>{up ? "↑" : "↓"}</span>
                        {new Date(t.inserted_at).toLocaleString("vi-VN", {
                          hour: "2-digit",
                          minute: "2-digit",
                          day: "2-digit",
                          month: "2-digit",
                          year: "numeric",
                        })}
                      </span>
                    </td>
                    <td>
                      <span className={`badge ${typeBadge[t.type] || "user"}`}>
                        {typeLabel[t.type] || t.type}
                      </span>
                    </td>
                    <td className="small">{t.description}</td>
                    <td style={{ textAlign: "right" }}>
                      <Money value={t.amount} sign />
                    </td>
                    <td style={{ textAlign: "right" }}>{formatVND(t.balance_after)}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}

        {txMeta.total_pages > 1 && (
          <div className="row between mt">
            <button
              className="secondary small"
              disabled={page <= 1}
              onClick={() => setPage((p) => p - 1)}
            >
              ← Trước
            </button>
            <span className="small muted">
              Trang {page}/{txMeta.total_pages} · {txMeta.total} giao dịch
            </span>
            <button
              className="secondary small"
              disabled={page >= txMeta.total_pages}
              onClick={() => setPage((p) => p + 1)}
            >
              Sau →
            </button>
          </div>
        )}
      </div>
    </div>
  );
}
