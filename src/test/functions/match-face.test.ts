/* eslint-disable @typescript-eslint/no-explicit-any -- El test ejecuta un handler Deno con dobles de prueba. */
import fs from 'fs';
import path from 'path';
import { describe, it, expect, vi, beforeEach } from 'vitest';

// 1. Mock global fetch and Deno.env
const mockFetch = vi.fn();
global.fetch = mockFetch as any;

global.Deno = {
  env: {
    get: vi.fn((key) => {
      if (key === 'SERVICE_SECRET') return 'secret';
      if (key === 'RAILWAY_SERVICE_URL') return 'http://railway.test';
      if (key === 'SIMILARITY_THRESHOLD') return '0.55';
      return 'test-key';
    })
  }
} as any;

// 2. Mock Supabase Client
const mockSupabaseClient = {
  auth: {
    getUser: vi.fn(),
  },
  rpc: vi.fn(),
  from: vi.fn(() => mockSupabaseClient),
  select: vi.fn(() => mockSupabaseClient),
  eq: vi.fn(() => mockSupabaseClient),
  in: vi.fn(() => mockSupabaseClient),
  single: vi.fn(),
  is: vi.fn(() => mockSupabaseClient),
  limit: vi.fn(() => mockSupabaseClient),
  maybeSingle: vi.fn(),
  insert: vi.fn(() => mockSupabaseClient),
  upsert: vi.fn().mockResolvedValue({ error: null }),
  storage: {
    from: vi.fn(() => mockSupabaseClient),
    upload: vi.fn(),
    getPublicUrl: vi.fn(),
    remove: vi.fn(),
  }
};

const createClientMock = vi.fn(() => mockSupabaseClient);

// 3. Extract and load the handler from the Deno file
const filePath = path.resolve(__dirname, '../../../supabase/functions/match-face/index.ts');
let code = fs.readFileSync(filePath, 'utf-8');

// Strip out imports
code = code.replace(/import .*;/g, '');
code = `const CONSENT_VERSION = '2026-11-30';\n` + code;

// Capture the handler passed to `serve`
let handler: (req: Request) => Promise<Response>;
const serveMock = (fn: any) => { handler = fn; };

// Evaluate the code in this context
const evalContext = new Function('serve', 'createClient', 'Deno', 'fetch', 'FormData', 'File', code);
evalContext(serveMock, createClientMock, global.Deno, global.fetch, FormData, File);

describe('match-face Edge Function', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockSupabaseClient.auth.getUser.mockResolvedValue({ data: { user: { id: '123' } }, error: null });
    mockSupabaseClient.maybeSingle.mockResolvedValue({ data: { id: 'consent' }, error: null });
    mockSupabaseClient.rpc.mockImplementation((name) => Promise.resolve(name === 'check_and_log_face_search' ? { data: { ok: true }, error: null } : name === 'save_face_search_matches' ? { data: true, error: null } : { data: [{ id: 'photo1', similarity: 0.8 }], error: null }));
    mockFetch.mockResolvedValue({
      ok: true,
      json: async () => ({ embedding: [0.1, 0.2, 0.3] })
    } as any);
  });

  it('rejects requests without session', async () => {
    const req = new Request('http://localhost', { method: 'POST' });
    const res = await handler(req);
    expect(res.status).toBe(401);
    const json = await res.json();
    expect(json.error).toBe('Missing Authorization header');
  });

  it('requires current consent before contacting Railway', async () => {
    mockSupabaseClient.maybeSingle.mockResolvedValue({ data: null, error: null });
    const res = await handler(new Request('http://localhost', { method: 'POST', headers: { Authorization: 'Bearer token' } }));
    expect(res.status).toBe(403);
    expect(await res.json()).toEqual({ error: 'consent_required' });
    expect(res.headers.get('Cache-Control')).toBe('no-store');
    expect(mockFetch).not.toHaveBeenCalled();
  });

  it('blocks rate limited requests before contacting Railway', async () => {
    mockSupabaseClient.rpc.mockResolvedValue({ data: { ok: false, retry_after: 60 }, error: null });
    const res = await handler(new Request('http://localhost', { method: 'POST', headers: { Authorization: 'Bearer token' } }));
    expect(res.status).toBe(429);
    expect(await res.json()).toEqual({ error: 'rate_limited', retry_after: 60 });
    expect(mockFetch).not.toHaveBeenCalled();
  });

  it('arms fetch to Railway with correct headers', async () => {
    const formData = new FormData();
    formData.append('file', new File(['test'], 'test.jpg', { type: 'image/jpeg' }));
    const req = new Request('http://localhost', {
      method: 'POST',
      headers: { 'Authorization': 'Bearer token' }
    });
    req.formData = async () => formData;

    await handler(req);

    expect(mockFetch).toHaveBeenCalledWith('http://railway.test/compare', expect.objectContaining({
      method: 'POST',
      headers: { 'X-Service-Secret': 'secret' }
    }));
  });

  it('does not persist embedding and invokes RPC correctly', async () => {
    const formData = new FormData();
    formData.append('file', new File(['test'], 'test.jpg', { type: 'image/jpeg' }));
    const req = new Request('http://localhost', {
      method: 'POST',
      headers: { 'Authorization': 'Bearer token' }
    });
    req.formData = async () => formData;

    const res = await handler(req);
    expect(res.status).toBe(200);

    // RPC was called
    expect(mockSupabaseClient.rpc).toHaveBeenCalledWith('match_event_photos', {
      query_embedding: '[0.1,0.2,0.3]',
      match_threshold: 0.55,
      match_count: 50,
      filter_region_id: null,
      filter_sport_id: null,
      filter_event_date: null,
      filter_photographer_id: null,
      filter_city: null,
    });

    expect(mockSupabaseClient.rpc).toHaveBeenCalledWith('save_face_search_matches', {
      p_user: '123', p_version: '2026-11-30', p_matches: [{ id: 'photo1', similarity: 0.8 }],
    });
    // El embedding no se persiste.
    // Ensure insert was NEVER called
    expect(mockSupabaseClient.insert).not.toHaveBeenCalled();
    expect(mockSupabaseClient.storage.upload).not.toHaveBeenCalled();
  });
});
