import { useEffect, useState, useSyncExternalStore } from "react";
import { api } from "./api";
import { useAuth } from "./auth";
import {
  browserPushAvailable,
  onBrowserPushChanged,
  refreshBrowserPush,
  savedBrowserPush,
  subscribeBrowserPush,
  unsubscribeBrowserPush,
} from "./browserPush";

export function BrowserPushSettings() {
  const { user } = useAuth();
  const userId = user?.id;
  const available = browserPushAvailable();
  const [serverEnabled, setServerEnabled] = useState(false);
  const enabled = useSyncExternalStore(
    onBrowserPushChanged,
    () => Boolean(userId && savedBrowserPush()?.userId === userId),
  );
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    if (!available || !userId) return;
    let active = true;
    api.browserPushStatus().then(({ enabled }) => {
      if (active) setServerEnabled(enabled);
    }).catch(() => {});
    return () => { active = false; };
  }, [available, userId]);

  useEffect(() => {
    if (!enabled || !serverEnabled || !userId) return;
    if (Notification.permission !== "granted") {
      void unsubscribeBrowserPush(userId).catch(() => {});
    } else {
      void refreshBrowserPush(userId).catch(() => {});
    }
  }, [enabled, serverEnabled, userId]);

  if (!available || !serverEnabled || !userId) return null;

  const toggle = async () => {
    setBusy(true);
    setError("");
    try {
      if (enabled) await unsubscribeBrowserPush(userId);
      else await subscribeBrowserPush(userId);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Không lưu được cài đặt thông báo.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="side-nav side-push">
      <button type="button" className="side-nav-item" title="Thông báo qua trình duyệt Chrome" aria-pressed={enabled} disabled={busy} onClick={toggle}>
        <span className="side-nav-ic" aria-hidden="true">🔔</span>
        {busy ? "Đang cập nhật…" : enabled ? "Tắt thông báo" : "Bật thông báo"}
      </button>
      {error && <p className="small muted" role="status">{error}</p>}
    </div>
  );
}
