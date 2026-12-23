import {
  createContext,
  useContext,
  useEffect,
  useState,
  type ReactNode,
} from "react";
import { api, ApiError, tokenStore, type User } from "./api";
import { syncBrowserPushAccount } from "./browserPush";

interface AuthState {
  user: User | null;
  loading: boolean;
  login: (username: string, password: string) => Promise<User>;
  logout: () => Promise<void>;
  refresh: () => Promise<void>;
}

const AuthContext = createContext<AuthState | undefined>(undefined);

export function AuthProvider({ children }: { children: ReactNode }) {
  const [user, setUser] = useState<User | null>(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    const token = tokenStore.get();
    if (!token) {
      void syncBrowserPushAccount(null);
      setLoading(false);
      return;
    }
    api
      .me()
      .then(async (res) => {
        if (tokenStore.get() !== token) return;
        await syncBrowserPushAccount(res.user.id);
        if (tokenStore.get() === token) setUser(res.user);
      })
      .catch(async (error: unknown) => {
        // Lỗi mạng/5xx tạm thời không phải hết phiên: giữ token và đăng ký thông báo.
        if (!(error instanceof ApiError && error.status === 401)) return;
        if (tokenStore.get() !== token && tokenStore.get() !== null) return;
        await syncBrowserPushAccount(null);
        if (tokenStore.get() === token || tokenStore.get() === null) {
          tokenStore.clear();
          setUser(null);
        }
      })
      .finally(() => setLoading(false));
  }, []);

  const login = async (username: string, password: string) => {
    const res = await api.login(username, password);
    // Revoke the old browser owner before making the new account visible.
    await syncBrowserPushAccount(res.user.id);
    tokenStore.set(res.token);
    setUser(res.user);
    return res.user;
  };

  const logout = async () => {
    const session = tokenStore.get();
    const revocation = syncBrowserPushAccount(null);
    // Báo backend đăng xuất; lỗi mạng thì bỏ qua.
    api.logout().catch(() => {});
    await revocation;
    if (tokenStore.get() === session) {
      tokenStore.clear();
      setUser(null);
    }
  };

  const refresh = async () => {
    try {
      const session = tokenStore.get();
      const res = await api.me();
      if (tokenStore.get() === session) {
        await syncBrowserPushAccount(res.user.id);
        if (tokenStore.get() === session) setUser(res.user);
      }
    } catch {
      /* ignore */
    }
  };

  return (
    <AuthContext.Provider value={{ user, loading, login, logout, refresh }}>
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth(): AuthState {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error("useAuth must be used within AuthProvider");
  return ctx;
}
