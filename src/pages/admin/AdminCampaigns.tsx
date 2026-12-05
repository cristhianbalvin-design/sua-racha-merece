import { useState, useEffect } from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { toast } from 'sonner';
import { supabase } from '@/lib/supabase';
import { KIT_STAGES, KIT_STAGE_LABELS, KIT_STAGE_ERRORS, type KitStage } from '@/features/buky/lib/kitTimeline';
import { motion, AnimatePresence } from 'framer-motion';
import { Plus, Check, Trash2, Image as ImageIcon, Edit, Eye, EyeOff } from 'lucide-react';
import { apiGetCampaigns, apiAddCampaign, apiUpdateCampaign, apiDeleteCampaign, apiGetSports, apiGetRegions, apiUploadCampaignImage, apiGetParticipationCountsByCampaign } from '@/lib/mockApi';
import type { CampaignStatus, Campaign } from '@/data/mockData';

const spring = { type: "spring" as const, duration: 0.4, bounce: 0 };

const formatCampMonth = (dateStr?: string) => {
  if (!dateStr) return '—';
  const [y, m, d] = dateStr.split('-');
  const dateObj = new Date(Number(y), Number(m) - 1, Number(d), 12, 0, 0);
  const str = dateObj.toLocaleDateString('pt-BR', { month: 'long', year: 'numeric' });
  return str.charAt(0).toUpperCase() + str.slice(1);
};

const statusColor: Record<string, string> = {
  'Aberto': 'bg-secondary/20 text-secondary',
  'Concluído': 'bg-success/20 text-success',
  'Eliminado': 'bg-destructive/20 text-destructive',
  'Qualificado': 'bg-accent/20 text-accent',
};

const AdminCampaigns = () => {
  const qc = useQueryClient();
  const [selectedStages, setSelectedStages] = useState<Record<string, KitStage>>({});
  const [updatingStage, setUpdatingStage] = useState<string | null>(null);
  const [nameFilter, setNameFilter] = useState('');
  const [sportFilter, setSportFilter] = useState('Todos');
  const [monthFilter, setMonthFilter] = useState('Todos');
  const [statusFilter, setStatusFilter] = useState('Todos');
  const [showCreate, setShowCreate] = useState(false);
  const [editingCampaignId, setEditingCampaignId] = useState<string | null>(null);

  // List state
  const [campaignsList, setCampaignsList] = useState<Campaign[]>([]);
  const [sportsList, setSportsList] = useState<string[]>([]);
  const [regionsList, setRegionsList] = useState<string[]>([]);
  const [participantCounts, setParticipantCounts] = useState<Record<string, number>>({});

  useEffect(() => {
    apiGetCampaigns().then(setCampaignsList);
    apiGetSports().then(setSportsList);
    apiGetRegions().then(setRegionsList);
    apiGetParticipationCountsByCampaign().then(setParticipantCounts);
  }, []);

  // Create form state
  const [cName, setCName] = useState('');
  const [cSport, setCSport] = useState('');
  const [cRegion, setCRegion] = useState('');
  const [cCity, setCCity] = useState('');
  const [cStart, setCStart] = useState('');
  const [cEnd, setCEnd] = useState('');
  const [cDesc, setCDesc] = useState('');
  const [cQuestion, setCQuestion] = useState('');
  const [cWinners, setCWinners] = useState('');
  const [cPrize, setCPrize] = useState('');
  const [cImageFile, setCImageFile] = useState<File | null>(null);
  const [cImagePreview, setCImagePreview] = useState('');
  const [cImageMobileFile, setCImageMobileFile] = useState<File | null>(null);
  const [cImageMobilePreview, setCImageMobilePreview] = useState('');

  const [plan, setPlan] = useState<'Freemium'|'Premium'|'Ambos'>('Ambos');
  const [igOptional, setIgOptional] = useState(false);
  const [igHashtags, setIgHashtags] = useState('#3bukchallenge');
  const [formSubmitted, setFormSubmitted] = useState(false);
  const [isSubmitting, setIsSubmitting] = useState(false);

  // Today's date in YYYY-MM-DD format (used as min for date pickers)
  const today = new Date().toISOString().split('T')[0];

  const sorted = [...campaignsList].sort((a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime());

  const monthsList = Array.from(new Set(campaignsList.map(c => formatCampMonth(c.startDate)))).filter(Boolean);

  const filtered = sorted.filter((c) => {
    if (nameFilter && !(c.name || '').toLowerCase().includes(nameFilter.toLowerCase())) return false;
    if (sportFilter !== 'Todos' && c.sport !== sportFilter) return false;
    if (monthFilter !== 'Todos' && formatCampMonth(c.startDate) !== monthFilter) return false;
    if (statusFilter !== 'Todos' && c.status !== statusFilter) return false;
    return true;
  });

  const handleCreateSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const isEditing = !!editingCampaignId;
    if ((!cImageFile || !cImageMobileFile) && !isEditing) return;
    if (isSubmitting) return;

    setIsSubmitting(true);
    let imageUrl = '';
    let imageUrlMobile = '';

    if (cImageFile) {
      imageUrl = await apiUploadCampaignImage(cImageFile) || '';
    }
    if (cImageMobileFile) {
      imageUrlMobile = await apiUploadCampaignImage(cImageMobileFile) || '';
    }

    if (!isEditing && (!imageUrl || !imageUrlMobile)) {
      setIsSubmitting(false);
      return;
    }

    if (isEditing) {
      const updates: Partial<Campaign> = {
        name: cName,
        sport: cSport,
        city: cCity,
        region: cRegion,
        startDate: cStart,
        endDate: cEnd,
        description: cDesc,
        question: cQuestion,
        winnersCount: parseInt(cWinners, 10),
        prize: cPrize,
        plan,
        instagramOptional: igOptional,
        instagramHashtags: igHashtags,
      };
      if (imageUrl) updates.imageUrl = imageUrl;
      if (imageUrlMobile) updates.imageUrlMobile = imageUrlMobile;
      
      await apiUpdateCampaign(editingCampaignId, updates);
    } else {
      const newCamp: Campaign = {
        id: `camp-${Date.now()}`,
        name: cName,
        sport: cSport,
        sportIcon: '🏆',
        city: cCity,
        region: cRegion,
        startDate: cStart,
        endDate: cEnd,
        description: cDesc,
        question: cQuestion,
        winnersCount: parseInt(cWinners, 10),
        prize: cPrize,
        imageUrl,
        imageUrlMobile,
        plan,
        instagramOptional: igOptional,
        instagramHashtags: igHashtags,
        status: 'Aberto',
        createdAt: new Date().toISOString()
      };
      
      const createdCampaign = await apiAddCampaign(newCamp);
      if (!createdCampaign) {
        setIsSubmitting(false);
        return;
      }
    }

    setCampaignsList(await apiGetCampaigns());
    setFormSubmitted(true);
    setIsSubmitting(false);
    
    setTimeout(() => {
      setFormSubmitted(false);
      setShowCreate(false);
      setEditingCampaignId(null);
      setCName(''); setCSport(''); setCRegion(''); setCCity(''); setCStart(''); setCEnd(''); setCDesc(''); setCQuestion(''); setCWinners(''); setCPrize(''); setCImageFile(null); setCImagePreview(''); setCImageMobileFile(null); setCImageMobilePreview('');
      setPlan('Ambos'); setIgOptional(false); setIgHashtags('#3bukchallenge');
    }, 2500);
  };

  const handleEditClick = (campaign: Campaign) => {
    setEditingCampaignId(campaign.id);
    setCName(campaign.name);
    setCSport(campaign.sport);
    setCRegion(campaign.region);
    setCCity(campaign.city);
    setCStart(campaign.startDate);
    setCEnd(campaign.endDate);
    setCDesc(campaign.description);
    setCQuestion(campaign.question || '');
    setCWinners(campaign.winnersCount.toString());
    setCPrize(campaign.prize);
    setPlan(campaign.plan || 'Ambos');
    setIgOptional(campaign.instagramOptional || false);
    setIgHashtags(campaign.instagramHashtags || '#3bukchallenge');
    
    setCImagePreview(campaign.imageUrl || '');
    setCImageMobilePreview(campaign.imageUrlMobile || '');
    setCImageFile(null);
    setCImageMobileFile(null);
    
    setShowCreate(true);
  };

  const handleToggleVisibility = async (id: string, currentHidden: boolean) => {
    const nextHidden = !currentHidden;
    // Optimistic
    setCampaignsList(prev => prev.map(c => c.id === id ? { ...c, isHidden: nextHidden } : c));
    await apiUpdateCampaign(id, { isHidden: nextHidden });
  };

  const handleImageChange = (file?: File) => {
    if (!file) return;
    setCImageFile(file);
    setCImagePreview(URL.createObjectURL(file));
  };

  const handleImageMobileChange = (file?: File) => {
    if (!file) return;
    setCImageMobileFile(file);
    setCImageMobilePreview(URL.createObjectURL(file));
  };

  const handleStatusChange = async (id: string, newStatus: CampaignStatus) => {
    // Optimistic update
    setCampaignsList(prev => prev.map(c => c.id === id ? { ...c, status: newStatus } : c));
    await apiUpdateCampaign(id, { status: newStatus });
  };

  const handleKitStageUpdate = async (campaign: Campaign) => {
    const stage = selectedStages[campaign.id] ?? campaign.kitStage ?? 'inicio';
    if (updatingStage || !window.confirm('Os participantes serão avisados quando a etapa avançar.')) return;
    setUpdatingStage(campaign.id);
    try {
      const { data, error } = await supabase.rpc('admin_set_campaign_kit_stage', {
        p_campaign_id: campaign.id, p_stage: stage, p_notify: true,
      });
      if (error) throw error;
      const result = data as { notified: number };
      setCampaignsList(prev => prev.map(c => c.id === campaign.id ? { ...c, kitStage: stage } : c));
      setSelectedStages(prev => { const next = { ...prev }; delete next[campaign.id]; return next; });
      toast.success(`Etapa atualizada. Participantes avisados: ${result.notified}.`);
      await Promise.all([
        qc.invalidateQueries({ queryKey: ['buky', 'campaigns'] }),
        qc.invalidateQueries({ queryKey: ['buky', 'campaigns-open'] }),
        qc.invalidateQueries({ queryKey: ['buky', 'campaign', campaign.id] }),
        qc.invalidateQueries({ queryKey: ['buky', 'kit-timeline', campaign.id] }),
      ]);
    } catch (error) {
      const message = String((error as { message?: string })?.message ?? '');
      const code = Object.keys(KIT_STAGE_ERRORS).find(key => message.includes(key));
      toast.error(code ? KIT_STAGE_ERRORS[code] : 'Não foi possível atualizar a etapa. Tente novamente.');
    } finally {
      setUpdatingStage(null);
    }
  };

  const handleDeleteCampaign = async (id: string, campaignName: string) => {
    if (window.confirm(`Tem certeza que deseja excluir a campanha "${campaignName}"? Isso também irá excluir todas as participações vinculadas a ela.`)) {
      try {
        await apiDeleteCampaign(id);
        setCampaignsList(prev => prev.filter(c => c.id !== id));
      } catch (err) {
        console.error('Error deleting campaign:', err);
      }
    }
  };

  return (
    <div className="max-w-5xl mx-auto">
      <div className="flex items-center justify-between mb-6">
        <h1 className="font-bold italic text-2xl text-foreground">CAMPANHAS</h1>
        <motion.button
          onClick={() => {
            setEditingCampaignId(null);
            setCName(''); setCSport(''); setCRegion(''); setCCity(''); setCStart(''); setCEnd(''); setCDesc(''); setCQuestion(''); setCWinners(''); setCPrize(''); setCImageFile(null); setCImagePreview(''); setCImageMobileFile(null); setCImageMobilePreview('');
            setPlan('Ambos'); setIgOptional(false); setIgHashtags('#3bukchallenge');
            setShowCreate(true);
          }}
          whileHover={{ scale: 1.03 }}
          whileTap={{ scale: 0.97 }}
          transition={spring}
          className="bg-primary text-primary-foreground text-ui text-xs px-5 py-2.5 rounded-xl btn-shadow flex items-center gap-2"
        >
          <Plus size={16} />
          NOVA CAMPANHA
        </motion.button>
      </div>

      {/* Filters */}
      <div className="grid grid-cols-1 md:grid-cols-4 gap-4 mb-6">
        <input
          type="text"
          value={nameFilter}
          onChange={(e) => setNameFilter(e.target.value)}
          placeholder="Buscar campanha..."
          className="bg-card border border-border text-sm rounded-lg px-3 py-2 text-foreground focus:outline-none focus:ring-2 focus:ring-primary"
        />
        <select
          value={sportFilter}
          onChange={(e) => setSportFilter(e.target.value)}
          className="bg-card border border-border text-sm rounded-lg px-3 py-2 text-foreground focus:outline-none focus:ring-2 focus:ring-primary cursor-pointer"
        >
          <option value="Todos">Todos os esportes</option>
          {sportsList.map((s) => (
            <option key={s} value={s}>{s}</option>
          ))}
        </select>
        <select
          value={monthFilter}
          onChange={(e) => setMonthFilter(e.target.value)}
          className="bg-card border border-border text-sm rounded-lg px-3 py-2 text-foreground focus:outline-none focus:ring-2 focus:ring-primary cursor-pointer"
        >
          <option value="Todos">Todos os meses</option>
          {monthsList.map((m) => (
            <option key={m} value={m}>{m}</option>
          ))}
        </select>
        <select
          value={statusFilter}
          onChange={(e) => setStatusFilter(e.target.value)}
          className="bg-card border border-border text-sm rounded-lg px-3 py-2 text-foreground focus:outline-none focus:ring-2 focus:ring-primary cursor-pointer"
        >
          <option value="Todos">Todos os estados</option>
          <option value="Aberto">Aberto</option>
          <option value="Concluído">Concluído</option>
          <option value="Eliminado">Eliminado</option>
          <option value="Qualificado">Qualificado</option>
        </select>
      </div>

      {/* Report table */}
      <div className="bg-card rounded-2xl card-shadow overflow-hidden">
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-border">
                <th className="text-left px-4 py-3 text-ui text-xs text-muted-foreground">CAMPANHA</th>
                <th className="text-left px-4 py-3 text-ui text-xs text-muted-foreground">ESPORTE</th>
                <th className="text-left px-4 py-3 text-ui text-xs text-muted-foreground">MÊS DA CAMPANHA</th>
                <th className="text-left px-4 py-3 text-ui text-xs text-muted-foreground">PARTICIPANTES</th>
                <th className="text-left px-4 py-3 text-ui text-xs text-muted-foreground">ESTADO DA CAMPANHA</th>
                <th className="text-left px-4 py-3 text-ui text-xs text-muted-foreground">ETAPA DO KIT</th>
                <th className="px-4 py-3"></th>
              </tr>
            </thead>
            <tbody className="divide-y divide-border">
              {filtered.length === 0 ? (
                <tr>
                  <td colSpan={7} className="px-4 py-8 text-center text-muted-foreground">
                    Nenhuma campanha encontrada.
                  </td>
                </tr>
              ) : (
                filtered.map((c) => (
                  <tr key={c.id}>
                    <td className="px-4 py-3 text-foreground font-bold">{c.name || 'N/A'}</td>
                    <td className="px-4 py-3 text-muted-foreground">{c.sportIcon} {c.sport}</td>
                    <td className="px-4 py-3 text-muted-foreground">{formatCampMonth(c.startDate)}</td>
                    <td className="px-4 py-3">
                      <span className="inline-flex min-w-8 justify-center rounded-full bg-primary/15 px-2.5 py-1 text-xs font-bold text-primary">
                        {participantCounts[c.id] || 0}
                      </span>
                    </td>
                    <td className="px-4 py-3">
                      <select
                        value={c.status}
                        onChange={(e) => handleStatusChange(c.id, e.target.value as CampaignStatus)}
                        className={`text-xs font-bold px-3 py-1 rounded-full appearance-none cursor-pointer outline-none focus:ring-2 focus:ring-ring ${statusColor[c.status] || 'bg-muted text-muted-foreground'}`}
                      >
                        <option value="Aberto">Aberto</option>
                        <option value="Concluído">Concluído</option>
                        <option value="Eliminado">Eliminado</option>
                        <option value="Qualificado">Qualificado</option>
                      </select>
                    </td>
                    <td className="px-4 py-3">
                      <div className="flex flex-col gap-2">
                        <select
                          aria-label={`Etapa do Kit: ${c.name}`}
                          value={selectedStages[c.id] ?? c.kitStage ?? 'inicio'}
                          onChange={(e) => setSelectedStages(prev => ({ ...prev, [c.id]: e.target.value as KitStage }))}
                          disabled={updatingStage !== null}
                          className="bg-card border border-border text-sm rounded-lg px-3 py-2 text-foreground focus:outline-none focus:ring-2 focus:ring-primary cursor-pointer"
                        >
                          {KIT_STAGES.map(stage => <option key={stage} value={stage}>{KIT_STAGE_LABELS[stage]}</option>)}
                        </select>
                        <button type="button" onClick={() => void handleKitStageUpdate(c)} disabled={updatingStage !== null} className="bg-primary text-primary-foreground text-ui text-xs px-3 py-2 rounded-xl disabled:opacity-60">
                          Atualizar etapa
                        </button>
                      </div>
                    </td>
                    <td className="px-4 py-3 text-right">
                      <div className="flex justify-end gap-1">
                        <button
                          onClick={() => handleToggleVisibility(c.id, !!c.isHidden)}
                          title={c.isHidden ? "Mostrar campanha" : "Ocultar campanha"}
                          className={`p-1.5 rounded-md transition-colors ${c.isHidden ? 'text-muted-foreground hover:bg-muted' : 'text-primary hover:bg-primary/10'}`}
                        >
                          {c.isHidden ? <EyeOff size={16} /> : <Eye size={16} />}
                        </button>
                        <button
                          onClick={() => handleEditClick(c)}
                          title="Editar campanha"
                          className="p-1.5 text-muted-foreground hover:text-accent hover:bg-accent/10 rounded-md transition-colors"
                        >
                          <Edit size={16} />
                        </button>
                        <button
                          onClick={() => handleDeleteCampaign(c.id, c.name || 'N/A')}
                          title="Excluir campanha"
                          className="p-1.5 text-muted-foreground hover:text-destructive hover:bg-destructive/10 rounded-md transition-colors"
                        >
                          <Trash2 size={16} />
                        </button>
                      </div>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Create campaign modal */}
      <AnimatePresence>
        {showCreate && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            className="fixed inset-0 z-50 flex items-center justify-center bg-background/80 backdrop-blur-sm px-4"
          >
            <motion.div
              initial={{ scale: 0.95 }}
              animate={{ scale: 1 }}
              exit={{ scale: 0.95 }}
              className="bg-card rounded-2xl p-6 card-shadow max-w-lg w-full max-h-[90vh] overflow-y-auto"
            >
              {!formSubmitted ? (
                <form onSubmit={handleCreateSubmit} className="space-y-4">
                  <h3 className="font-bold italic text-lg text-foreground mb-2">
                    {editingCampaignId ? 'ATUALIZAR CAMPANHA' : 'CRIAR CAMPANHA'}
                  </h3>

                  <div>
                    <label className="text-ui text-xs text-muted-foreground block mb-2">NOME DA CAMPANHA</label>
                    <input type="text" value={cName} onChange={(e) => setCName(e.target.value)} className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all" placeholder="Ex: Desafio Corrida 3BUK" required />
                  </div>

                  <div>
                    <label className="text-ui text-xs text-muted-foreground block mb-2">ESPORTE</label>
                    <select value={cSport} onChange={(e) => setCSport(e.target.value)} className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all appearance-none" required>
                      <option value="">Selecione</option>
                      {sportsList.map((s) => (
                        <option key={s} value={s}>{s}</option>
                      ))}
                    </select>
                  </div>

                  <div className="grid grid-cols-2 gap-4">
                    <div>
                      <label className="text-ui text-xs text-muted-foreground block mb-2">ESTADO</label>
                      <select value={cRegion} onChange={(e) => setCRegion(e.target.value)} className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all appearance-none" required>
                        <option value="">Selecione</option>
                        {regionsList.map((r) => (
                          <option key={r} value={r}>{r}</option>
                        ))}
                      </select>
                    </div>
                    <div>
                      <label className="text-ui text-xs text-muted-foreground block mb-2">CIDADE</label>
                      <input type="text" value={cCity} onChange={(e) => setCCity(e.target.value)} className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all" placeholder="São Paulo" required />
                    </div>
                  </div>

                  <div className="grid grid-cols-2 gap-4">
                    <div>
                      <label className="text-ui text-xs text-muted-foreground block mb-2">DATA DE INÍCIO</label>
                      <input type="date" value={cStart} min={today} onChange={(e) => { setCStart(e.target.value); if (cEnd && e.target.value > cEnd) setCEnd(''); }} className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all" required />
                    </div>
                    <div>
                      <label className="text-ui text-xs text-muted-foreground block mb-2">DATA DE FIM</label>
                      <input type="date" value={cEnd} min={cStart || today} onChange={(e) => setCEnd(e.target.value)} className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all" required />
                    </div>
                  </div>

                  <div>
                    <label className="text-ui text-xs text-muted-foreground block mb-2">DESCRIÇÃO DO DESAFIO</label>
                    <textarea value={cDesc} onChange={(e) => setCDesc(e.target.value)} className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all resize-none h-24" placeholder="Descreva o desafio..." required />
                  </div>

                  <div>
                    <label className="text-ui text-xs text-muted-foreground block mb-2">PERGUNTA PARA O ATLETA</label>
                    <input
                      type="text"
                      value={cQuestion}
                      onChange={(e) => setCQuestion(e.target.value)}
                      className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all"
                      placeholder="Ex: Qual foi seu maior desafio superado neste treino?"
                    />
                    <p className="text-xs text-muted-foreground mt-1.5">O atleta responderá a esta pergunta ao enviar a evidência do desafio.</p>
                  </div>

                  <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                    <div>
                      <label className="text-ui text-xs text-muted-foreground block mb-2">IMAGEM DESKTOP</label>
                      <label className="block cursor-pointer rounded-xl border border-dashed border-border bg-input/60 p-3 transition-colors hover:border-primary/70">
                        <input
                          type="file"
                          accept="image/*"
                          className="hidden"
                          onChange={(e) => handleImageChange(e.target.files?.[0])}
                        />
                        {cImagePreview ? (
                          <img
                            src={cImagePreview}
                            alt="Preview desktop"
                            className="h-40 w-full rounded-lg object-cover"
                          />
                        ) : (
                          <div className="flex h-40 flex-col items-center justify-center gap-2 text-center rounded-lg bg-background/40 text-muted-foreground px-2">
                            <ImageIcon size={26} className="text-primary" />
                            <span className="text-sm font-bold">Anexar imagem</span>
                            <span className="text-[10px] leading-tight">1920x1080px (16:9)</span>
                          </div>
                        )}
                      </label>
                    </div>

                    <div>
                      <label className="text-ui text-xs text-muted-foreground block mb-2">IMAGEM CELULAR</label>
                      <label className="block cursor-pointer rounded-xl border border-dashed border-border bg-input/60 p-3 transition-colors hover:border-primary/70">
                        <input
                          type="file"
                          accept="image/*"
                          className="hidden"
                          onChange={(e) => handleImageMobileChange(e.target.files?.[0])}
                        />
                        {cImageMobilePreview ? (
                          <img
                            src={cImageMobilePreview}
                            alt="Preview celular"
                            className="h-40 w-full rounded-lg object-cover"
                          />
                        ) : (
                          <div className="flex h-40 flex-col items-center justify-center gap-2 text-center rounded-lg bg-background/40 text-muted-foreground px-2">
                            <ImageIcon size={26} className="text-primary" />
                            <span className="text-sm font-bold">Anexar imagem</span>
                            <span className="text-[10px] leading-tight">1080x1920px (9:16)</span>
                          </div>
                        )}
                      </label>
                    </div>
                  </div>

                  {/* Plan */}
                  <div>
                    <label className="text-ui text-xs text-muted-foreground block mb-2">TIPO DE PLANO</label>
                    <div className="flex gap-3">
                      {['Freemium', 'Premium', 'Ambos'].map((p) => (
                        <motion.button
                          key={p}
                          type="button"
                          onClick={() => setPlan(p as 'Freemium' | 'Premium' | 'Ambos')}
                          whileHover={{ scale: 1.03 }}
                          whileTap={{ scale: 0.97 }}
                          transition={spring}
                          className={`flex-1 text-xs font-bold py-2.5 rounded-xl transition-colors ${
                            plan === p ? 'bg-primary text-primary-foreground' : 'bg-muted text-muted-foreground'
                          }`}
                        >
                          {p.toUpperCase()}
                        </motion.button>
                      ))}
                    </div>
                  </div>

                  <div className="grid grid-cols-2 gap-4">
                    <div>
                      <label className="text-ui text-xs text-muted-foreground block mb-2">QTD GANHADORES</label>
                      <input type="number" min="1" value={cWinners} onChange={(e) => setCWinners(e.target.value)} className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all" placeholder="3" required />
                    </div>
                    <div>
                      <label className="text-ui text-xs text-muted-foreground block mb-2">PRÊMIO</label>
                      <input type="text" value={cPrize} onChange={(e) => setCPrize(e.target.value)} className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all" placeholder="Tênis Nike — R$350" required />
                    </div>
                  </div>

                  {/* Instagram optional */}
                  <div className="bg-muted/50 rounded-xl p-4 space-y-3">
                    <label className="flex items-center gap-3 cursor-pointer">
                      <div
                        onClick={() => setIgOptional(!igOptional)}
                        className={`w-5 h-5 rounded-md flex items-center justify-center transition-colors ${
                          igOptional ? 'bg-primary' : 'bg-muted'
                        }`}
                      >
                        {igOptional && <Check size={14} className="text-primary-foreground" />}
                      </div>
                      <span className="text-foreground text-sm font-bold">Habilitar publicação no Instagram (opcional)</span>
                    </label>
                    {igOptional && (
                      <motion.div initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }}>
                        <label className="text-ui text-xs text-muted-foreground block mb-2">HASHTAGS</label>
                        <input
                          type="text"
                          value={igHashtags}
                          onChange={(e) => setIgHashtags(e.target.value)}
                          className="w-full bg-input text-foreground rounded-lg px-4 py-3 input-shadow focus:ring-2 focus:ring-ring outline-none transition-all"
                          placeholder="#3bukchallenge #3bukrun"
                        />
                        <p className="text-xs text-muted-foreground mt-1.5">Separe as hashtags por espaço</p>
                      </motion.div>
                    )}
                  </div>

                  <div className="flex gap-3">
                    <motion.button
                      type="button"
                      onClick={() => setShowCreate(false)}
                      whileHover={{ scale: 1.03 }}
                      whileTap={{ scale: 0.97 }}
                      transition={spring}
                      className="flex-1 bg-muted text-foreground text-ui text-xs py-3 rounded-xl"
                    >
                      CANCELAR
                    </motion.button>
                    <motion.button
                      type="submit"
                      disabled={(!cImageFile || !cImageMobileFile) && !editingCampaignId || isSubmitting}
                      whileHover={{ scale: 1.03 }}
                      whileTap={{ scale: 0.97 }}
                      transition={spring}
                      className="flex-1 bg-primary text-primary-foreground text-ui text-xs py-3 rounded-xl btn-shadow disabled:opacity-60 disabled:pointer-events-none"
                    >
                      {isSubmitting ? 'SALVANDO...' : (editingCampaignId ? 'ATUALIZAR CAMPANHA' : 'PUBLICAR CAMPANHA')}
                    </motion.button>
                  </div>
                </form>
              ) : (
                <div className="text-center py-8">
                  <span className="text-5xl block mb-3">✅</span>
                  <h3 className="font-bold italic text-lg text-foreground mb-2">Campanha publicada!</h3>
                </div>
              )}
            </motion.div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
};

export default AdminCampaigns;
