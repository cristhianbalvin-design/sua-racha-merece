import { describe, expect, it, vi } from "vitest";
import { render } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";

const auth = vi.hoisted(() => ({ value: { user: { id: "a" } as { id: string } | null, loading: false } }));
vi.mock("@/contexts/AuthContext", () => ({ useAuth: () => auth.value }));
import { SessionCacheReset } from "./SessionCacheReset";

describe("R01 · caché por cuenta", () => {
  it("borra los datos de la cuenta anterior al cambiar de usuario", () => {
    const qc = new QueryClient();
    qc.setQueryData(["buky", "events", "mine"], [{ id: "ev1" }]);
    const ui = () => <QueryClientProvider client={qc}><SessionCacheReset /></QueryClientProvider>;
    const { rerender } = render(ui());
    expect(qc.getQueryData(["buky", "events", "mine"])).toBeDefined();
    auth.value = { user: { id: "b" }, loading: false };
    rerender(ui());
    expect(qc.getQueryData(["buky", "events", "mine"])).toBeUndefined();
  });

  it("no borra nada mientras la sesión carga o sigue siendo la misma", () => {
    const qc = new QueryClient();
    auth.value = { user: { id: "a" }, loading: false };
    const ui = () => <QueryClientProvider client={qc}><SessionCacheReset /></QueryClientProvider>;
    const { rerender } = render(ui());
    qc.setQueryData(["wallet"], { balance_cents: 100 });
    auth.value = { user: { id: "a" }, loading: true };
    rerender(ui());
    auth.value = { user: { id: "a" }, loading: false };
    rerender(ui());
    expect(qc.getQueryData(["wallet"])).toEqual({ balance_cents: 100 });
  });
});
