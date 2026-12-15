import { useEffect } from "react";
import { useSearchParams } from "react-router-dom";

type Status = "success" | "pending" | "failure";

const textos: Record<Status, { titulo: string; texto: string }> = {
  success: { titulo: "Pagamento recebido", texto: "Seu saldo é atualizado em instantes. Volte ao app 3buk para ver." },
  pending: { titulo: "Pagamento em análise", texto: "Assim que o Mercado Pago confirmar, o saldo aparece no app 3buk." },
  failure: { titulo: "Pagamento não concluído", texto: "Nada foi cobrado. Volte ao app 3buk e tente de novo." },
};

/** Enlace que reabre la app nativa en Meu saldo, con el resultado del pago. */
export function appReturnLink(status: Status) {
  return `tresbuk://app/perfil/saldo?pagamento=${status}`;
}

/**
 * Página pública de retorno de Mercado Pago para pagos hechos desde la app nativa.
 * No pide inicio de sesión: solo informa el resultado y reabre la app.
 */
export default function PagamentoConcluido() {
  const [params] = useSearchParams();
  const raw = params.get("pagamento");
  const status: Status = raw === "success" || raw === "pending" ? raw : "failure";
  const link = appReturnLink(status);
  const t = textos[status];

  useEffect(() => {
    const timer = window.setTimeout(() => { window.location.href = link; }, 600);
    return () => window.clearTimeout(timer);
  }, [link]);

  return (
    <main className="flex min-h-[100svh] flex-col items-center justify-center bg-black px-6 text-center text-white">
      <p className="text-sm font-bold uppercase tracking-[0.14em] text-[#39ff14]">3buk</p>
      <h1 className="mt-3 text-3xl font-black italic uppercase">{t.titulo}</h1>
      <p className="mt-3 max-w-sm text-[15px] text-[#b3b3b3]">{t.texto}</p>
      <a href={link} className="mt-8 flex h-14 w-full max-w-sm items-center justify-center rounded-full bg-[#39ff14] text-lg font-black italic uppercase text-black">
        Voltar ao app 3buk
      </a>
      <a href="/app/perfil/saldo" className="mt-4 text-sm text-[#b3b3b3] underline">Estou no computador: abrir meu saldo no site</a>
    </main>
  );
}
