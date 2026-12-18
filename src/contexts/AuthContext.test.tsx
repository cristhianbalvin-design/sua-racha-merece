import { render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

type Listener = (event: string, session: unknown) => void;
const h = vi.hoisted(() => ({
  listener: null as null | ((event: string, session: unknown) => void),
  getSession: vi.fn(),
  refreshSession: vi.fn(),
  single: vi.fn(),
}));
vi.mock("../lib/supabase", () => ({
  supabase: {
    auth: {
      onAuthStateChange: (cb: Listener) => { h.listener = cb; return { data: { subscription: { unsubscribe: () => undefined } } }; },
      getSession: h.getSession,
      refreshSession: h.refreshSession,
      signOut: vi.fn(),
    },
    from: () => ({ select: () => ({ eq: () => ({ single: h.single }) }) }),
  },
}));
import { AuthProvider, hasStoredSession, useAuth } from "./AuthContext";

function Probe() {
  const { user, loading } = useAuth();
  return <p>{loading ? "loading" : user ? `user:${user.id}` : "anon"}</p>;
}
const profile = { id: "u1", name: "Ana", email: "a@x.com", plan: "Freemium", role: "USUARIO" };
const session = { user: { id: "u1", email: "a@x.com" } };

describe("AuthContext (R02)", () => {
  beforeEach(() => {
    vi.useRealTimers();
    localStorage.clear();
    h.getSession.mockReset(); h.refreshSession.mockReset(); h.single.mockReset();
  });

  it("detecta la sesión guardada", () => {
    expect(hasStoredSession()).toBe(false);
    localStorage.setItem("sb-ref-auth-token", "{}");
    expect(hasStoredSession()).toBe(true);
  });

  it("sin sesión guardada queda como visitante", async () => {
    h.getSession.mockResolvedValue({ data: { session: null } });
    render(<AuthProvider><Probe /></AuthProvider>);
    await waitFor(() => expect(screen.getByText("anon")).toBeTruthy());
    expect(h.refreshSession).not.toHaveBeenCalled();
  });

  it("si la sesión llega vacía pero está guardada, la recupera en lugar de cerrar sesión", async () => {
    localStorage.setItem("sb-ref-auth-token", "{}");
    h.getSession.mockResolvedValue({ data: { session: null } });
    h.refreshSession
      .mockResolvedValueOnce({ data: { session: null }, error: { name: "AuthRetryableFetchError", status: 0, message: "Failed to fetch" } })
      .mockResolvedValue({ data: { session }, error: null });
    h.single.mockResolvedValue({ data: profile, error: null });
    render(<AuthProvider><Probe /></AuthProvider>);
    expect(screen.getByText("loading")).toBeTruthy();
    await waitFor(() => expect(screen.getByText("user:u1")).toBeTruthy(), { timeout: 5000 });
  });

  it("si la sesión ya no vale, manda a iniciar sesión", async () => {
    localStorage.setItem("sb-ref-auth-token", "{}");
    h.getSession.mockResolvedValue({ data: { session: null } });
    h.refreshSession.mockResolvedValue({ data: { session: null }, error: { name: "AuthApiError", status: 400, message: "Invalid Refresh Token" } });
    render(<AuthProvider><Probe /></AuthProvider>);
    await waitFor(() => expect(screen.getByText("anon")).toBeTruthy());
    expect(h.refreshSession).toHaveBeenCalledTimes(1);
  });

  it("un fallo de red al leer el perfil se reintenta", async () => {
    h.getSession.mockResolvedValue({ data: { session } });
    h.single
      .mockResolvedValueOnce({ data: null, error: { code: "", status: 0, message: "Failed to fetch" } })
      .mockResolvedValue({ data: profile, error: null });
    render(<AuthProvider><Probe /></AuthProvider>);
    await waitFor(() => expect(screen.getByText("user:u1")).toBeTruthy(), { timeout: 5000 });
    expect(h.single).toHaveBeenCalledTimes(2);
  });

  it("al cerrar sesión de verdad queda como visitante", async () => {
    h.getSession.mockResolvedValue({ data: { session } });
    h.single.mockResolvedValue({ data: profile, error: null });
    localStorage.setItem("sb-ref-auth-token", "{}");
    render(<AuthProvider><Probe /></AuthProvider>);
    await waitFor(() => expect(screen.getByText("user:u1")).toBeTruthy());
    h.listener?.("SIGNED_OUT", null);
    await waitFor(() => expect(screen.getByText("anon")).toBeTruthy());
  });
});
