import type { LucideIcon } from "lucide-react";
import {
  Activity,
  Award,
  BadgeCheck,
  Bell,
  Camera,
  CalendarDays,
  ClipboardCheck,
  ClipboardList,
  Dumbbell,
  FileText,
  Flame,
  Gift,
  Handshake,
  Image,
  LayoutDashboard,
  ListChecks,
  Map as MapIcon,
  Megaphone,
  MessageSquare,
  Settings,
  ShieldCheck,
  ShoppingBag,
  Ticket,
  Trophy,
  UserCheck,
  UserPlus,
  Users,
  Wallet,
  Banknote,
  Route as RouteIcon,
  BarChart3,
} from "lucide-react";
import { SHOW_FACE_SEARCH } from "@/config/features";

/** Contadores pendientes que el menú puede mostrar (solo los que ya tienen consulta en el front). */
export type AdminBadgeKey = "pendingEvents" | "pendingCreatorRequests" | "pendingPayouts" | "pendingPhotos";

export type AdminNavItem = {
  to: string;
  label: string;
  description: string;
  icon: LucideIcon;
  badge?: AdminBadgeKey;
};

export type AdminNavGroup = { id: string; label: string; items: AdminNavItem[] };

const buky = (path: string) => `/admin/buky/${path}`;

/**
 * Arquitectura de información del painel admin. Fuente única para el menú lateral,
 * el título de cada página y su descripción. Todo el texto visible en pt-BR.
 */
export function buildAdminNav(showFaceSearch: boolean = SHOW_FACE_SEARCH): AdminNavGroup[] {
  const groups: AdminNavGroup[] = [
    {
      id: "overview",
      label: "Visão geral",
      items: [
        { to: "/admin/dashboard", label: "Dashboard", description: "Visão geral da plataforma com dados em tempo real.", icon: LayoutDashboard },
        { to: "/admin/relatorio", label: "Relatório", description: "Números principais de usuários, campanhas e participações.", icon: BarChart3 },
      ],
    },
    {
      id: "people",
      label: "Pessoas",
      items: [
        { to: "/admin/usuarios", label: "Usuários", description: "Atletas cadastrados: busca, perfil, bloqueio e exportação.", icon: Users },
        ...(showFaceSearch
          ? [{ to: "/admin/fotografos", label: "Fotógrafos", description: "Fotógrafos disponíveis para as campanhas e eventos.", icon: Camera }]
          : []),
      ],
    },
    {
      id: "events",
      label: "Eventos",
      items: [
        { to: buky("eventos"), label: "Eventos", description: "Revise, aprove ou rejeite os eventos criados pelos organizadores.", icon: CalendarDays, badge: "pendingEvents" },
        { to: buky("eventos/solicitacoes"), label: "Solicitações de organizador", description: "Pedidos de atletas que querem criar eventos.", icon: UserPlus, badge: "pendingCreatorRequests" },
        { to: buky("eventos/organizadores"), label: "Organizadores", description: "Fotógrafos e líderes habilitados para lançar eventos.", icon: UserCheck },
        { to: buky("pagamentos-eventos"), label: "Pagamentos de eventos", description: "Repasses a organizadores, ganhos de fotos e ajustes de eventos.", icon: Banknote, badge: "pendingPayouts" },
      ],
    },
    {
      id: "buky",
      label: "Jogo Buky",
      items: [
        { to: buky("ao-vivo"), label: "Ao vivo", description: "Indicadores da semana e treinos acontecendo agora.", icon: Activity },
        { to: buky("mapa-calor"), label: "Mapa de calor", description: "Onde os atletas estão treinando, por cidade.", icon: Flame },
        { to: buky("rotas"), label: "Rotas", description: "Rotas oficiais e de atletas.", icon: RouteIcon },
        { to: buky("ranking"), label: "Ranking", description: "Ranking mensal por cidade ou Brasil, cupons e convites.", icon: Trophy },
        { to: buky("treinos"), label: "Treinos e atletas", description: "Treinos registrados e validação de passagens.", icon: Dumbbell },
        { to: buky("avisos"), label: "Avisos", description: "Avisos enviados aos atletas no app.", icon: Bell },
        { to: buky("config"), label: "Configurações do jogo", description: "Parâmetros do Buky e testadores de rotas.", icon: Settings },
      ],
    },
    {
      id: "campaigns",
      label: "Campanhas 3BUK",
      items: [
        { to: "/admin/campanhas", label: "Campanhas de patrocínio", description: "Campanhas da 3BUK em que atletas se inscrevem para ganhar kits.", icon: Megaphone },
        { to: "/admin/participacoes", label: "Participações", description: "Inscrições dos atletas nas campanhas de patrocínio.", icon: ClipboardList },
        { to: "/admin/qualificacao", label: "Qualificação", description: "Pontuação: (compromisso + continuidade) × atitude, máximo 9,5.", icon: ClipboardCheck },
        { to: "/admin/ganhadores", label: "Ganhadores", description: "Atletas selecionados em cada campanha.", icon: Award },
      ],
    },
    {
      id: "sponsorship",
      label: "Sorteios e patrocinadores",
      items: [
        { to: buky("campanhas"), label: "Sorteios Buky", description: "Campanhas mensais de sorteio com os Bukys enviados pelos atletas.", icon: Gift },
        { to: buky("patrocinadores"), label: "Patrocinadores", description: "Marcas patrocinadoras e suas equipes.", icon: Handshake },
        { to: buky("patrocinio-3buk"), label: "Patrocínio 3buk", description: "Edições do patrocínio 3buk, perguntas do vídeo e entregas.", icon: BadgeCheck },
        { to: buky("cupons-parceiros"), label: "Cupons de parceiros", description: "Cupons oferecidos pelos patrocinadores aos atletas.", icon: Ticket },
      ],
    },
    ...(showFaceSearch
      ? [{
          id: "photos",
          label: "Fotos",
          items: [
            { to: "/admin/fotos", label: "Fotos de eventos", description: "Envio de fotos em lote para o reconhecimento facial.", icon: Image },
            { to: "/admin/fotos/moderacao", label: "Moderação de fotos", description: "Revise as fotos enviadas antes de entrarem na busca facial.", icon: ShieldCheck, badge: "pendingPhotos" as const },
          ],
        }]
      : []),
    {
      id: "finance",
      label: "Financeiro",
      items: [
        { to: "/admin/creditos", label: "Saldo dos atletas", description: "Saldo em reais dos atletas, recargas e devoluções.", icon: Wallet },
        { to: buky("loja"), label: "Loja", description: "Pedidos, produtos, descontos e modo de pagamento da loja.", icon: ShoppingBag },
      ],
    },
    {
      id: "content",
      label: "Conteúdo e cadastros",
      items: [
        { to: "/admin/popups", label: "Popups do home", description: "Popups exibidos na página inicial.", icon: MessageSquare },
        { to: "/admin/termos", label: "Termos e condições", description: "Termos de uso e política de privacidade exibidos no cadastro.", icon: FileText },
        { to: "/admin/esportes", label: "Esportes", description: "Esportes disponíveis nas campanhas e perfis.", icon: ListChecks },
        { to: "/admin/regioes", label: "Estados", description: "Estados do Brasil usados nas campanhas.", icon: MapIcon },
      ],
    },
  ];
  return groups;
}

/** Páginas fuera del menú que igual necesitan título. */
const EXTRA_PAGES: AdminNavItem[] = [
  { to: "/admin/perfil", label: "Perfil do administrador", description: "Seus dados de acesso ao painel.", icon: Users },
];

/** Devuelve el ítem cuya ruta coincide con más precisión con el pathname (prefijo más largo). */
export function findAdminNavItem(pathname: string, groups: AdminNavGroup[] = buildAdminNav()): AdminNavItem | undefined {
  const path = pathname.replace(/\/+$/, "");
  let best: AdminNavItem | undefined;
  for (const item of [...groups.flatMap((g) => g.items), ...EXTRA_PAGES]) {
    if ((path === item.to || path.startsWith(`${item.to}/`)) && (!best || item.to.length > best.to.length)) best = item;
  }
  return best;
}

/** Grupo al que pertenece la página actual (para la miga de pan). */
export function findAdminNavGroup(pathname: string, groups: AdminNavGroup[] = buildAdminNav()): AdminNavGroup | undefined {
  const item = findAdminNavItem(pathname, groups);
  return item ? groups.find((g) => g.items.includes(item)) : undefined;
}
