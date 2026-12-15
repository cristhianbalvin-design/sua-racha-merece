import { Link, Outlet, useLocation, useNavigate } from 'react-router-dom';
import { User as UserIcon, LogOut, Menu, X, Bell, BellRing } from 'lucide-react';
import { useAuth } from '@/contexts/AuthContext';
import Logo from './Logo';
import OneSignal from 'react-onesignal';
import { useEffect, useState } from 'react';
import { toast } from 'sonner';
import AdminNav from './admin/AdminNav';
import { findAdminNavItem } from './admin/adminNavConfig';

const AdminLayout = () => {
  const location = useLocation();
  const navigate = useNavigate();
  const { user, isAdmin, logout } = useAuth();
  const nativePermission = () =>
    typeof window !== 'undefined' && 'Notification' in window
      ? window.Notification.permission
      : 'default';

  const [pushEnabled, setPushEnabled] = useState(nativePermission() === 'granted');

  const handleLogout = async () => {
    try {
      if (typeof OneSignal !== 'undefined' && OneSignal.User) {
        await OneSignal.logout();
      }
    } catch (err) {
      console.error("OneSignal logout error:", err);
    }
    await logout();
    navigate('/');
  };

  useEffect(() => {
    const setupOneSignal = async () => {
      try {
        if (user?.id && typeof OneSignal !== 'undefined' && OneSignal.User) {
          await OneSignal.login(user.id);
          OneSignal.User.addTag("role", "admin");
        }
      } catch (err) {
        console.error("OneSignal admin setup error:", err);
      }
    };
    setupOneSignal();
  }, [user]);

  const handleEnablePush = async () => {
    const current = nativePermission();

    if (current === 'granted') {
      toast.info("Push já ativo", {
        description: "As notificações já estão ativadas neste dispositivo.",
      });
      setPushEnabled(true);
      return;
    }

    if (current === 'denied') {
      toast.error("Permissão bloqueada", {
        description: "Ative as notificações nas configurações do navegador.",
      });
      return;
    }

    if (typeof OneSignal !== 'undefined' && OneSignal.Notifications) {
      OneSignal.Notifications.requestPermission();
      // Escuchar la respuesta del diálogo del navegador
      const onPermissionChange = (granted: boolean) => {
        setPushEnabled(granted);
        if (granted) {
          OneSignal.User?.addTag("role", "admin");
          toast.success("Push ativado", {
            description: "Você receberá notificações de novos registros de atletas.",
          });
        } else {
          toast.error("Permissão negada", {
            description: "Habilite as notificações nas configurações do navegador.",
          });
        }
        OneSignal.Notifications.removeEventListener('permissionChange', onPermissionChange);
      };
      OneSignal.Notifications.addEventListener('permissionChange', onPermissionChange);
    }
  };

  const [menuOpen, setMenuOpen] = useState(false);
  // Cierra el menú móvil al navegar.
  useEffect(() => setMenuOpen(false), [location.pathname]);
  const current = findAdminNavItem(location.pathname);

  const pushButton = (
    <button
      type="button"
      onClick={handleEnablePush}
      disabled={pushEnabled}
      className={`flex w-full items-center gap-2 rounded-lg px-3 py-2 text-sm font-bold transition-colors ${
        pushEnabled
          ? 'cursor-default bg-primary/10 text-primary'
          : 'bg-primary text-primary-foreground hover:opacity-90'
      }`}
    >
      {pushEnabled ? <BellRing size={16} /> : <Bell size={16} />}
      {pushEnabled ? 'Notificações ativas' : 'Ativar notificações'}
    </button>
  );

  const account = (
    <div className="space-y-2 border-t border-border p-3">
      {pushButton}
      <div className="flex items-center gap-2">
        <Link to="/admin/perfil" className="flex min-w-0 flex-1 items-center gap-3 rounded-lg px-2 py-1.5 hover:bg-muted">
          {user?.avatar ? (
            <img src={user.avatar} alt={user.name} className="h-8 w-8 flex-shrink-0 rounded-full bg-muted object-cover img-outline" />
          ) : (
            <span className="flex h-8 w-8 flex-shrink-0 items-center justify-center rounded-full bg-muted img-outline">
              <UserIcon size={16} className="text-muted-foreground" />
            </span>
          )}
          <span className="min-w-0">
            <span className="block truncate text-sm font-bold text-foreground">{user?.name || 'Administrador'}</span>
            <span className="block text-[11px] text-muted-foreground">{isAdmin ? 'Administrador' : 'Admin'} · Meu perfil</span>
          </span>
        </Link>
        <button
          type="button"
          onClick={handleLogout}
          title="Sair"
          aria-label="Sair"
          className="flex h-9 w-9 flex-shrink-0 items-center justify-center rounded-full text-muted-foreground transition-colors hover:bg-muted hover:text-foreground"
        >
          <LogOut size={16} />
        </button>
      </div>
    </div>
  );

  return (
    <div className="min-h-svh bg-background lg:flex">
      {/* Barra lateral (escritorio) */}
      <aside className="sticky top-0 hidden h-svh w-64 flex-shrink-0 flex-col border-r border-border bg-card lg:flex">
        <Link to="/admin/dashboard" className="flex items-center gap-2 bg-admin-header px-4 py-4">
          <Logo size="sm" />
          <span className="text-xs font-bold text-foreground/80">Painel admin</span>
        </Link>
        <div className="flex-1 overflow-y-auto px-2 py-3">
          <AdminNav />
        </div>
        {account}
      </aside>

      {/* Barra superior (móvil) */}
      <header className="sticky top-0 z-30 flex items-center gap-3 bg-admin-header px-4 py-3 lg:hidden" style={{ boxShadow: '0 1px 0 hsl(var(--border))' }}>
        <button
          type="button"
          onClick={() => setMenuOpen(true)}
          aria-label="Abrir menu"
          aria-expanded={menuOpen}
          className="flex h-9 w-9 items-center justify-center rounded-lg text-foreground hover:bg-black/20"
        >
          <Menu size={20} />
        </button>
        <Link to="/admin/dashboard" className="flex-shrink-0">
          <Logo size="sm" />
        </Link>
        <span className="min-w-0 truncate text-sm font-bold text-foreground">{current?.label ?? 'Painel admin'}</span>
      </header>

      {/* Menú lateral (móvil) */}
      {menuOpen && (
        <div className="fixed inset-0 z-50 lg:hidden" role="dialog" aria-modal="true" aria-label="Menu do admin">
          <button type="button" aria-label="Fechar menu" className="absolute inset-0 bg-black/60" onClick={() => setMenuOpen(false)} />
          <div className="absolute inset-y-0 left-0 flex w-72 max-w-[85vw] flex-col bg-card shadow-xl">
            <div className="flex items-center justify-between bg-admin-header px-4 py-3">
              <Logo size="sm" />
              <button
                type="button"
                onClick={() => setMenuOpen(false)}
                aria-label="Fechar menu"
                className="flex h-9 w-9 items-center justify-center rounded-lg text-foreground hover:bg-black/20"
              >
                <X size={20} />
              </button>
            </div>
            <div className="flex-1 overflow-y-auto px-2 py-3">
              <AdminNav />
            </div>
            {account}
          </div>
        </div>
      )}

      <main className="min-w-0 flex-1 p-4 md:p-8">
        <Outlet />
      </main>
    </div>
  );
};

export default AdminLayout;
