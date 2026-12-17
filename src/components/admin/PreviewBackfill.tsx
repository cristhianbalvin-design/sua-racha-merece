import { useCallback, useEffect, useRef, useState } from 'react';
import { supabase } from '@/lib/supabase';

/**
 * SQL 70: genera la vista previa con marca de agua de las fotos que aún no la tienen.
 * Llama a la Edge Function generate-photo-previews por lotes hasta que no quede ninguna.
 */
export function PreviewBackfill() {
  const [missing, setMissing] = useState<number | null>(null);
  const [running, setRunning] = useState(false);
  const [done, setDone] = useState(0);
  const [failed, setFailed] = useState<string[]>([]);
  const [error, setError] = useState<string | null>(null);
  const stop = useRef(false);

  const count = useCallback(async () => {
    const { count: n, error: e } = await supabase.from('event_photos').select('id', { count: 'exact', head: true }).is('preview_url', null);
    if (e) { setError('Não foi possível contar as fotos sem prévia.'); return; }
    setMissing(n ?? 0);
  }, []);
  useEffect(() => { void count(); }, [count]);

  const run = async () => {
    setRunning(true); setError(null); setDone(0); stop.current = false;
    const skip: string[] = [];
    try {
      for (let guard = 0; guard < 400 && !stop.current; guard++) {
        const { data, error: e } = await supabase.functions.invoke('generate-photo-previews', { body: { limit: 6, skip } });
        if (e) throw e;
        const r = data as { processed: number; failed: string[]; remaining: number | null };
        skip.push(...r.failed);
        setDone((d) => d + r.processed);
        setFailed([...skip]);
        setMissing(r.remaining);
        if (r.processed === 0 || (r.remaining ?? 0) - skip.length <= 0) break;
      }
    } catch {
      setError('A geração parou por um erro. Tente de novo: ela continua de onde parou.');
    } finally {
      setRunning(false);
      void count();
    }
  };

  return (
    <div className="bg-card border border-border rounded-xl p-4 space-y-2">
      <h2 className="font-bold">Prévias com marca d'água</h2>
      <p className="text-sm text-muted-foreground">
        Os atletas veem uma amostra com «3buk · AMOSTRA» até comprar. {missing === null ? 'Contando…' : missing === 0 ? 'Todas as fotos já têm prévia.' : `${missing} foto(s) ainda sem prévia.`}
      </p>
      {done > 0 && <p className="text-sm">{done} prévia(s) gerada(s) agora.</p>}
      {failed.length > 0 && <p className="text-sm text-destructive">{failed.length} foto(s) com erro (arquivo ausente ou inválido).</p>}
      {error && <p className="text-sm text-destructive">{error}</p>}
      <div className="flex gap-2">
        <button type="button" disabled={running || !missing} onClick={() => void run()} className="bg-primary text-primary-foreground text-xs font-bold px-4 py-2.5 rounded-xl disabled:opacity-50">
          {running ? 'Gerando…' : 'Gerar prévias'}
        </button>
        {running && <button type="button" onClick={() => { stop.current = true; }} className="bg-muted text-xs font-bold px-4 py-2.5 rounded-xl">Parar</button>}
      </div>
    </div>
  );
}
