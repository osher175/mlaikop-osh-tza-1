// HI.3 report. The caller's JWT is the only database credential. Reconstruction
// stays in this function. The browser receives the report, not the evidence rows.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { actorForAuthorizedMember, reconstructFromEvidence, HistoricalInventoryReportError } from '../../../src/lib/v2/historicalInventoryReport.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-mlaiko-manager-token',
};

const STATUS: Record<string, number> = {
  not_authenticated: 401,
  not_a_member: 403,
  analytics_required: 403,
  revoked_membership: 403,
  authorization_unavailable: 403,
  required_source_missing: 409,
  cross_business_snapshot: 403,
  snapshot_business_mismatch: 403,
  future_business_date: 422,
  invalid_business_date: 422,
  timeout: 504,
};

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const authorization = request.headers.get('Authorization');
  if (!supabaseUrl || !anonKey || !authorization) return json({ error: 'not_authenticated' }, 401);
  const managerToken = request.headers.get('x-mlaiko-manager-token');
  const userClient = createClient(supabaseUrl, anonKey, {
    global: {
      headers: {
        Authorization: authorization,
        ...(managerToken ? { 'x-mlaiko-manager-token': managerToken } : {}),
      },
    },
    auth: { persistSession: false },
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user) return json({ error: 'not_authenticated' }, 401);
  let body: { businessId?: string; businessDate?: string };
  try {
    body = await request.json();
  } catch {
    return json({ error: 'invalid_business_date' }, 422);
  }
  if (!body.businessId || !/^\d{4}-\d{2}-\d{2}$/.test(body.businessDate ?? '')) {
    return json({ error: 'invalid_business_date' }, 422);
  }
  const { data, error } = await userClient.rpc('historical_inventory_evidence', { p_business_id: body.businessId });
  if (error) return json({ error: codeFrom(error.message) }, STATUS[codeFrom(error.message)] ?? 500);
  try {
    const envelope = reconstructFromEvidence(
      actorForAuthorizedMember(userData.user.id, body.businessId),
      { businessId: body.businessId, businessDate: body.businessDate!, reconstructedAt: new Date().toISOString() },
      data ?? {},
    );
    return json(envelope, 200);
  } catch (caught) {
    const code = caught instanceof HistoricalInventoryReportError ? caught.code : 'report_failed';
    return json({ error: code }, STATUS[code] ?? 500);
  }
});

function codeFrom(message: string): string {
  const known = Object.keys(STATUS);
  return known.find((code) => message.includes(code)) ?? (message.toLowerCase().includes('timeout') ? 'timeout' : 'report_failed');
}

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}
