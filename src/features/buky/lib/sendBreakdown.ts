/**
 * B12 (informe 15/12): o ranking mensal conta todos os Bukys enviados, mas o histórico
 * (Kit 3buk e foto grátis) conta só os coletados correndo. Os presentes da 3buk não entram.
 */
const plural = (n: number, um: string, varios: string) => `${n} ${n === 1 ? um : varios}`;

export function sendBreakdownText(found: number, gift: number): string {
  return `Dos seus Bukys, ${plural(found, "foi coletado", "foram coletados")} correndo e ${plural(gift, "é presente", "são presentes")} da 3buk. `
    + "Todos contam no ranking mensal, mas no seu histórico (Kit 3buk e foto grátis) contam só os coletados correndo.";
}

export function sentToastText(amount: number, found: number, gift: number): string {
  const base = `Você enviou ${plural(amount, "Buky", "Bukys")} para o ranking mensal.`;
  if (gift <= 0) return base;
  return `${base} No histórico (Kit 3buk) contam só os ${found} coletados correndo; os ${gift} presentes da 3buk não contam.`;
}
