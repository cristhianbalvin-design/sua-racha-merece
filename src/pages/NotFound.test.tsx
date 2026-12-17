import { cleanup, render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import NotFound from "./NotFound";

beforeEach(() => { vi.spyOn(console, "error").mockImplementation(() => {}); });
afterEach(() => { cleanup(); vi.restoreAllMocks(); });

describe("página no encontrada", () => {
  it("en la web ofrece volver a la app e ir al inicio", () => {
    render(<MemoryRouter initialEntries={["/x"]}><NotFound native={false} /></MemoryRouter>);
    expect(screen.getByRole("link", { name: "Voltar ao app" })).toHaveAttribute("href", "tresbuk://app");
    expect(screen.getByRole("link", { name: "Ir ao início" })).toHaveAttribute("href", "/");
  });
  it("dentro de la app navega sin salir", () => {
    render(<MemoryRouter initialEntries={["/x"]}><NotFound native /></MemoryRouter>);
    expect(screen.getByRole("link", { name: "Voltar ao app" })).toHaveAttribute("href", "/app");
  });
});
