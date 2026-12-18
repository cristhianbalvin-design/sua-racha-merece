import React, { createContext, useContext, useState, useEffect, useRef } from "react";
import { supabase } from "../lib/supabase";
import type { User } from "../data/mockData";
import { clearAuthRedirect, persistAuthRedirect } from "../lib/authRedirect";

interface AuthContextType {
  user: User | null;
  isAdmin: boolean;
  isRecovery: boolean;
  loading: boolean;
  login: (email: string, password?: string) => Promise<void>;
  register: (email: string, password?: string, name?: string, acceptedTerms?: boolean) => Promise<void>;
  loginWithGoogle: (redirectTo?: string) => Promise<void>;
  logout: () => Promise<void>;
  updateUserContext: (updates: Partial<User>) => void;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

const wait = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
/** ¿Hay una sesión guardada en este dispositivo? (supabase-js la guarda como sb-<ref>-auth-token). */
export function hasStoredSession(): boolean {
  try {
    for (let i = 0; i < localStorage.length; i += 1) {
      const key = localStorage.key(i);
      if (key && key.startsWith('sb-') && key.endsWith('-auth-token') && localStorage.getItem(key)) return true;
    }
  } catch { /* almacenamiento no disponible */ }
  return false;
}
/** Error de red o del servidor (vale reintentar), frente a un rechazo real de la sesión. */
type MaybeError = { name?: string; status?: number; code?: string; message?: string } | null | undefined;
function isTransient(error: MaybeError): boolean {
  if (!error) return false;
  const status = Number(error.status ?? 0);
  if (error.name === 'AuthRetryableFetchError' || status === 0 || status >= 500) return true;
  return /fetch|network|timeout|load failed/i.test(String(error.message ?? ''));
}

export const AuthProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [user, setUser] = useState<User | null>(null);
  const [isAdmin, setIsAdmin] = useState(false);
  const [isRecovery, setIsRecovery] = useState(false);
  const [loading, setLoading] = useState(true);
  const isRecoveryRef = useRef(false);
  const userRef = useRef<User | null>(null);
  useEffect(() => { userRef.current = user; }, [user]);

  const mapAndSetUser = (data: any) => {
    const mappedUser: User = {
      id: data.id,
      name: data.name,
      email: data.email,
      city: data.city || '',
      country: data.country || '',
      sport: data.sport || '',
      phone: data.phone || '',
      gender: data.gender || '',
      birthDate: data.birth_date || '',
      avatar: data.avatar_url || '',
      plan: data.plan as 'Freemium' | 'Premium',
      userStatus: data.user_status as 'Ativo' | 'Desabilitado',
      campaignsParticipated: data.campaigns_participated,
      campaignsWon: data.campaigns_won,
      photos: [],
      acceptedTerms: data.accepted_terms,
      acceptedTermsAt: data.accepted_terms_at,
    };
    setUser(mappedUser);
    const userEmail = data.email?.toLowerCase() || '';
    setIsAdmin(data.role === 'ADMIN' || userEmail === 'admin@3buk.com' || userEmail === 'cristhianbalvin@gmail.com');
  };

  const fetchUserProfile = async (authId: string, authUser?: { email?: string; user_metadata?: any }) => {
    try {
      // R02 (informe 2): al volver de la galería, Android puede recrear la app sin red por un momento.
      // Un fallo de red al leer el perfil no debe dejar al usuario sin sesión: se reintenta.
      let data: Record<string, unknown> | null = null;
      let error: MaybeError = null;
      for (let attempt = 0; attempt < 4; attempt += 1) {
        if (attempt) await wait(500 * 2 ** attempt);
        ({ data, error } = await supabase.from('users').select('*').eq('id', authId).single());
        if (!error || error.code === 'PGRST116' || !isTransient(error)) break;
      }

      if (error) {
        // PGRST116 = no rows found — create profile for Google OAuth users
        if (error.code === 'PGRST116' && authUser) {
          const name =
            authUser.user_metadata?.full_name ||
            authUser.user_metadata?.name ||
            authUser.email?.split('@')[0] ||
            'Atleta';
          const { data: newProfile, error: insertError } = await supabase
            .from('users')
            .insert({
              id: authId,
              name,
              email: authUser.email || '',
              role: 'USUARIO',
              plan: 'Freemium',
              user_status: 'Ativo',
              campaigns_participated: 0,
              campaigns_won: 0,
              accepted_terms: false,
            })
            .select()
            .single();
          if (!insertError && newProfile) {
            sessionStorage.setItem('isNewUserFlow', 'true');
            mapAndSetUser(newProfile);
          } else {
            console.error('Error creating profile:', insertError);
          }
          return;
        }
        console.error('Error fetching profile:', error);
        // Sin perfil por un fallo pasajero: se mantiene el usuario que ya estaba cargado.
        if (userRef.current?.id !== authId) setUser(null);
        return;
      }

      if (data) {
        mapAndSetUser(data);
      }
    } catch (err) {
      console.error(err);
    } finally {
      setLoading(false);
    }
  };

  const clearSession = () => {
    setUser(null);
    setIsAdmin(false);
    setIsRecovery(false);
    setLoading(false);
  };
  const recovering = useRef(false);
  /** Reintenta recuperar la sesión guardada antes de mandar al usuario a iniciar sesión. */
  const recoverSession = async () => {
    if (recovering.current) return;
    recovering.current = true;
    try {
      for (let attempt = 0; attempt < 4; attempt += 1) {
        if (attempt) await wait(700 * 2 ** attempt);
        const { data, error } = await supabase.auth.refreshSession();
        if (data?.session?.user) { await fetchUserProfile(data.session.user.id, data.session.user); return; }
        if (error && !isTransient(error)) break; // la sesión ya no vale: hay que volver a entrar
        if (!error && !hasStoredSession()) break;
      }
      // Sin red tras varios intentos: si ya había usuario se mantiene; si no, a iniciar sesión.
      if (userRef.current) setLoading(false); else clearSession();
    } finally {
      recovering.current = false;
    }
  };

  useEffect(() => {
    // Register listener BEFORE getSession so the ref is set before getSession resolves
    const { data: { subscription } } = supabase.auth.onAuthStateChange((event, session) => {
      if (event === 'PASSWORD_RECOVERY') {
        isRecoveryRef.current = true;
        setIsRecovery(true);
        if (session?.user && window.location.pathname === '/patrocinador/acesso') {
          fetchUserProfile(session.user.id, session.user);
        } else {
          setLoading(false);
        }
        return;
      }
      if (session?.user) {
        fetchUserProfile(session.user.id, session.user);
      } else if (event !== 'SIGNED_OUT' && hasStoredSession()) {
        // R02: sesión vacía sin cierre de sesión real (p. ej. la renovación falló sin red).
        void recoverSession();
      } else {
        clearSession();
      }
    });

    // Check active session — skip if recovery event already fired
    supabase.auth.getSession().then(({ data: { session } }) => {
      if (session?.user) {
        if (!isRecoveryRef.current) {
          fetchUserProfile(session.user.id, session.user);
        }
      } else if (hasStoredSession()) {
        void recoverSession();
      } else {
        setLoading(false);
      }
    }).catch(() => { if (hasStoredSession()) void recoverSession(); else setLoading(false); });

    return () => subscription.unsubscribe();
  }, []);

  const login = async (email: string, password = 'password123') => {
    const { data, error } = await supabase.auth.signInWithPassword({
      email,
      password,
    });
    if (error) throw error;
    if (data?.session?.user) {
      // Check if the user's account is enabled before granting access
      const { data: profile } = await supabase
        .from('users')
        .select('user_status, role')
        .eq('id', data.session.user.id)
        .single();

      if (profile && profile.user_status === 'Desabilitado' && profile.role !== 'ADMIN') {
        await supabase.auth.signOut();
        throw new Error('Sua conta está desabilitada. Entre em contato com o administrador.');
      }

      await fetchUserProfile(data.session.user.id, data.session.user);
    }
  };

  const register = async (email: string, password = 'password123', name = 'Atleta', acceptedTerms = false) => {
    setLoading(true);
    const { data, error } = await supabase.auth.signUp({
      email,
      password,
      options: {
        data: { 
          name, 
          role: 'USUARIO',
          accepted_terms: acceptedTerms,
          accepted_terms_at: new Date().toISOString()
        }
      }
    });
    if (error) {
      setLoading(false);
      throw error;
    }

    if (data?.session?.user) {
      await fetchUserProfile(data.session.user.id, data.session.user);
    } else {
      setLoading(false);
    }

    // Enviar notificación Push al Administrador via Edge Function (evita CORS)
    try {
      await supabase.functions.invoke("send-push-notification", {
        body: { name, email },
      });
    } catch (err) {
      console.error("Error enviando push via edge function", err);
    }
  };

  const loginWithGoogle = async (redirectTo?: string) => {
    if (redirectTo && !redirectTo.startsWith('/patrocinador')) {
      persistAuthRedirect(redirectTo);
    } else {
      clearAuthRedirect();
    }

    const { error } = await supabase.auth.signInWithOAuth({
      provider: 'google',
      options: {
        redirectTo: `${window.location.origin}${redirectTo?.startsWith('/patrocinador') ? redirectTo : '/app'}`,
        queryParams: {
          prompt: 'select_account',
        },
      }
    });
    if (error) throw error;
  };

  const logout = async () => {
    await supabase.auth.signOut();
  };

  const updateUserContext = (updates: Partial<User>) => {
    setUser((prev) => prev ? { ...prev, ...updates } : null);
  };

  return (
    <AuthContext.Provider value={{ user, isAdmin, isRecovery, loading, login, register, loginWithGoogle, logout, updateUserContext }}>
      {children}
    </AuthContext.Provider>
  );
};

export const useAuth = () => {
  const context = useContext(AuthContext);
  if (context === undefined) {
    throw new Error("useAuth must be used within an AuthProvider");
  }
  return context;
};
