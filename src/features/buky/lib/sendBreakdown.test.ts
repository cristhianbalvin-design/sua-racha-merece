import { describe, expect, it } from "vitest";
import { sendBreakdownText, sentToastText } from "./sendBreakdown";

describe("B12 · desglose de Bukys enviados", () => {
  it("explica cuáles cuentan para el historial", () => {
    expect(sendBreakdownText(17, 10)).toBe("Dos seus Bukys, 17 foram coletados correndo e 10 são presentes da 3buk. Todos contam no ranking mensal, mas no seu histórico (Kit 3buk e foto grátis) contam só os coletados correndo.");
    expect(sendBreakdownText(1, 1)).toContain("1 foi coletado correndo e 1 é presente");
  });
  it("el aviso del envío solo menciona regalos cuando hay", () => {
    expect(sentToastText(27, 17, 0)).toBe("Você enviou 27 Bukys para o ranking mensal.");
    expect(sentToastText(27, 17, 10)).toBe("Você enviou 27 Bukys para o ranking mensal. No histórico (Kit 3buk) contam só os 17 coletados correndo; os 10 presentes da 3buk não contam.");
  });
});
