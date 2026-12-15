import { NextRequest, NextResponse } from 'next/server';

// 경로 탐색 및 라우트 혼동을 차단하기 위한 워크플로우 ID 화이트리스트
const WORKFLOW_ID_PATTERN = /^[A-Za-z0-9_-]{1,128}$/;
const BACKEND_TIMEOUT_MS = 15_000;

/**
 * GET /api/workflows/[id]
 * 백엔드 API로 워크플로우 정보 요청을 안전하게 프록시합니다.
 */
export async function GET(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await params;

    if (!id || !WORKFLOW_ID_PATTERN.test(id)) {
      return NextResponse.json(
        { error: '유효하지 않은 워크플로우 식별자 형식입니다.' },
        { status: 400 }
      );
    }

    const backendUrl = (
      process.env.BACKEND_INTERNAL_URL?.replace('/api/:path*', '') ||
      process.env.NEXT_PUBLIC_API_URL ||
      'http://localhost:3000'
    ).replace(/\/$/, '');

    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
    };

    const authorization = request.headers.get('authorization');
    if (authorization) {
      headers['Authorization'] = authorization;
    }

    const cookie = request.headers.get('cookie');
    if (cookie) {
      headers['Cookie'] = cookie;
    }

    const response = await fetch(`${backendUrl}/api/workflows/${id}`, {
      method: 'GET',
      headers,
      signal: AbortSignal.timeout(BACKEND_TIMEOUT_MS),
    });

    const contentType = response.headers.get('content-type') || '';
    if (!response.ok) {
      let errorMessage = '워크플로우 정보를 불러오지 못했습니다.';
      if (contentType.includes('application/json')) {
        try {
          const errorPayload = await response.json();
          errorMessage = errorPayload?.message || errorPayload?.error || errorMessage;
        } catch {
          // 비정상 JSON 응답 무시
        }
      }
      return NextResponse.json({ error: errorMessage }, { status: response.status });
    }

    const data = await response.json();
    return NextResponse.json(data);
  } catch (error) {
    console.error('[워크플로우 API 프록시] 조회 중 오류 발생:', error);
    return NextResponse.json(
      { error: '워크플로우 조회 중 서버 오류가 발생했습니다.' },
      { status: 500 }
    );
  }
}
