/**
 * n8n 워크플로우 프록시 라우트 단위 테스트
 * 프론트엔드가 n8n 컨테이너(n8n:5678)를 직접 호출하지 않고
 * 인증 헤더를 포함하여 백엔드(/api/workflows/:id)로만 위임하는지 검증합니다.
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

  it('n8n 직접 호출 없이 백엔드 API로 인증 헤더를 전달하고 data를 언래핑해야 함', async () => {
    mockFetch.mockResolvedValueOnce({
      ok: true,
      status: 200,
      headers: { get: () => 'application/json' },
      json: async () => ({
        success: true,
        data: { id: 'wf-123', name: '보안 테스트 워크플로우', nodes: [] },
      }),
    });

    const req = createMockRequest({
      authorization: 'Bearer test-jwt-token',
      cookie: 'token=cookie-jwt',
      'x-api-key': 'test-backend-key',
    });

    const res = await GET(req, { params: Promise.resolve({ id: 'wf-123' }) });
    const body = await res.json();

    expect(res.status).toBe(200);
    expect(body).toEqual({ id: 'wf-123', name: '보안 테스트 워크플로우', nodes: [] });
    expect(mockFetch).toHaveBeenCalledTimes(1);
    expect(mockFetch).toHaveBeenCalledWith('http://gonsai2-backend:3000/api/workflows/wf-123', {
      method: 'GET',
      headers: {
        'Content-Type': 'application/json',
        Authorization: 'Bearer test-jwt-token',
        Cookie: 'token=cookie-jwt',
        'X-API-Key': 'test-backend-key',
      },
    });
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

  it('경로 탐색 문자열이 포함된 ID를 URL 인코딩하여 백엔드에 전달해야 함', async () => {
    mockFetch.mockResolvedValueOnce({
      ok: false,
      status: 404,
      headers: { get: () => 'text/plain' },
      text: async () => 'Not Found',
    });

    const req = createMockRequest();
    const res = await GET(req, { params: Promise.resolve({ id: '../admin/users' }) });

    expect(res.status).toBe(404);
    expect(mockFetch).toHaveBeenCalledWith(
      'http://gonsai2-backend:3000/api/workflows/..%2Fadmin%2Fusers',
      expect.any(Object)
    );
  });
});
