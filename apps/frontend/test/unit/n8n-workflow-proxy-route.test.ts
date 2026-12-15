/**
 * n8n 워크플로우 프록시 라우트 단위 테스트
 * 프론트엔드가 n8n 컨테이너(n8n:5678)를 직접 호출하지 않고,
 * 엄격한 ID 화이트리스트 검증 후 인증 헤더를 포함하여 백엔드(/api/workflows/:id)로만 위임하는지 검증합니다.
 */

import type { NextRequest } from 'next/server';

jest.mock('next/server', () => ({
  NextResponse: {
    json: (body: unknown, init?: { status?: number }) => ({
      status: init?.status ?? 200,
      json: async () => body,
    }),
  },
}));

import { GET } from '../../src/app/api/n8n/workflows/[id]/route';
import { GET as GETWorkflowProxy } from '../../src/app/api/workflows/[id]/route';

function createMockRequest(headerEntries: Record<string, string> = {}): NextRequest {
  const lower = Object.fromEntries(
    Object.entries(headerEntries).map(([k, v]) => [k.toLowerCase(), v])
  );
  return {
    headers: {
      get: (name: string) => lower[name.toLowerCase()] ?? null,
    },
  } as unknown as NextRequest;
}

describe('GET /api/n8n/workflows/[id] 백엔드 위임 프록시', () => {
  const originalEnv = process.env;
  const mockFetch = jest.fn();

  beforeEach(() => {
    jest.resetAllMocks();
    process.env = {
      ...originalEnv,
      BACKEND_INTERNAL_URL: 'http://gonsai2-backend:3000/api/:path*',
      N8N_INTERNAL_URL: 'http://n8n:5678',
    };
    global.fetch = mockFetch as unknown as typeof fetch;
  });

  afterAll(() => {
    process.env = originalEnv;
  });

  it('유효한 워크플로우 ID에 대해 n8n 직접 호출 없이 백엔드로 JWT 인증 헤더를 전달하고 data를 언래핑해야 함', async () => {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      headers: { get: () => 'application/json' },
      json: async () => ({
        success: true,
        data: { id: 'wf_123-ABC', name: '보안 테스트 워크플로우', nodes: [] },
      }),
    });

    const req = createMockRequest({
      authorization: 'Bearer test-jwt-token',
      cookie: 'token=cookie-jwt',
    });

    const res = await GET(req, { params: Promise.resolve({ id: 'wf_123-ABC' }) });
    const body = await res.json();

    expect(res.status).toBe(200);
    expect(body).toEqual({ id: 'wf_123-ABC', name: '보안 테스트 워크플로우', nodes: [] });
    expect(mockFetch).toHaveBeenCalledTimes(1);
    expect(mockFetch).toHaveBeenCalledWith(
      'http://gonsai2-backend:3000/api/workflows/wf_123-ABC',
      expect.objectContaining({
        method: 'GET',
        headers: {
          'Content-Type': 'application/json',
          Authorization: 'Bearer test-jwt-token',
          Cookie: 'token=cookie-jwt',
        },
      })
    );
  });

  it('미인증 요청에 대해 백엔드의 401 응답을 그대로 반환해야 함', async () => {
    mockFetch.mockResolvedValueOnce({
      ok: false,
      status: 401,
      headers: { get: () => 'application/json' },
      json: async () => ({
        success: false,
        error: 'Authentication required',
        message: '유효한 인증 토큰이 필요합니다.',
      }),
    });

    const req = createMockRequest();
    const res = await GET(req, { params: Promise.resolve({ id: 'wf-123' }) });
    const body = await res.json();

    expect(res.status).toBe(401);
    expect(body.error).toBe('유효한 인증 토큰이 필요합니다.');
  });

  it.each([
    ['../credentials'],
    ['../admin/users'],
    ['..'],
    ['.'],
    ['%2e%2e'],
    ['..%2fcredentials'],
    ['wf/../../secret'],
    ['wf id'],
    [''],
    ['a'.repeat(129)],
  ])(
    '경로 탐색 또는 비정상 식별자(%s) 입력 시 백엔드를 호출하지 않고 즉시 400을 반환해야 함',
    async (badId) => {
      const req = createMockRequest({ authorization: 'Bearer admin-jwt' });
      const res = await GET(req, { params: Promise.resolve({ id: badId }) });
      const body = await res.json();

      expect(res.status).toBe(400);
      expect(body.error).toBe('유효하지 않은 워크플로우 식별자 형식입니다.');
      expect(mockFetch).not.toHaveBeenCalled();
    }
  );

  it('백엔드 연결 오류 발생 시 내부 예외 원문을 노출하지 않고 일반화된 500 메시지를 반환해야 함', async () => {
    const consoleSpy = jest.spyOn(console, 'error').mockImplementation(() => {});
    mockFetch.mockRejectedValueOnce(new Error('connect ECONNREFUSED 172.20.0.5:3000'));

    const req = createMockRequest({ authorization: 'Bearer test-jwt' });
    const res = await GET(req, { params: Promise.resolve({ id: 'wf-123' }) });
    const body = await res.json();

    expect(res.status).toBe(500);
    expect(body.error).toBe('워크플로우 조회 중 서버 오류가 발생했습니다.');
    expect(body.error).not.toContain('172.20.0.5');
    consoleSpy.mockRestore();
  });
});

describe('GET /api/workflows/[id] 백엔드 위임 프록시', () => {
  const originalEnv = process.env;
  const mockFetch = jest.fn();

  beforeEach(() => {
    jest.resetAllMocks();
    process.env = {
      ...originalEnv,
      BACKEND_INTERNAL_URL: 'http://gonsai2-backend:3000/api/:path*',
    };
    global.fetch = mockFetch as unknown as typeof fetch;
  });

  afterAll(() => {
    process.env = originalEnv;
  });

  it('유효한 워크플로우 ID에 대해 JWT 헤더만 백엔드로 전달하고 응답을 반환해야 함', async () => {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      headers: { get: () => 'application/json' },
      json: async () => ({ success: true, data: { id: 'wf-999' } }),
    });

    const req = createMockRequest({
      authorization: 'Bearer jwt-999',
      cookie: 'token=c-999',
    });

    const res = await GETWorkflowProxy(req, { params: Promise.resolve({ id: 'wf-999' }) });
    const body = await res.json();

    expect(res.status).toBe(200);
    expect(body).toEqual({ success: true, data: { id: 'wf-999' } });
    expect(mockFetch).toHaveBeenCalledWith(
      'http://gonsai2-backend:3000/api/workflows/wf-999',
      expect.objectContaining({
        method: 'GET',
        headers: {
          'Content-Type': 'application/json',
          Authorization: 'Bearer jwt-999',
          Cookie: 'token=c-999',
        },
      })
    );
  });

  it.each([['../credentials'], ['..'], ['.'], ['%2e%2e']])(
    '비정상 식별자(%s) 입력 시 백엔드 호출 없이 400을 반환해야 함',
    async (badId) => {
      const req = createMockRequest({ authorization: 'Bearer jwt-999' });
      const res = await GETWorkflowProxy(req, { params: Promise.resolve({ id: badId }) });

      expect(res.status).toBe(400);
      expect(mockFetch).not.toHaveBeenCalled();
    }
  );
});
