/**
 * 워크플로우 상세 조회 프록시 라우트
 *
 * 프론트엔드 컨테이너에서 n8n 내부 네트워크를 분리하기 위해
 * 모든 요청을 인증·권한 검증이 적용된 백엔드 API(/api/workflows/:id)로 위임합니다.
 */

import { NextRequest, NextResponse } from 'next/server';

export async function GET(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await params;

    // Docker 내부 네트워크(gonsai2-network) 또는 로컬 백엔드 URL 결정
    const backendBaseUrl = (
      process.env.BACKEND_INTERNAL_URL?.replace('/api/:path*', '') ||
      process.env.NEXT_PUBLIC_API_URL ||
      'http://localhost:3000'
    ).replace(/\/$/, '');

    // 호출자의 인증 헤더(JWT Bearer 토큰·쿠키·API 키)를 그대로 백엔드로 전달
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

    const apiKey = request.headers.get('x-api-key');
    if (apiKey) {
      headers['X-API-Key'] = apiKey;
    }

    const backendResponse = await fetch(
      `${backendBaseUrl}/api/workflows/${encodeURIComponent(id)}`,
      {
        method: 'GET',
        headers,
      }
    );

    const contentType = backendResponse.headers.get('content-type') || '';
    if (!backendResponse.ok) {
      const errorPayload = contentType.includes('application/json')
        ? await backendResponse.json()
        : { error: await backendResponse.text() };
      return NextResponse.json(
        {
          error:
            errorPayload?.message ||
            errorPayload?.error ||
            `백엔드 워크플로우 조회 오류: ${backendResponse.status}`,
        },
        { status: backendResponse.status }
      );
    }

    const payload = await backendResponse.json();
    // 기존 응답 호환성을 위해 data 필드가 래핑된 경우 언래핑하여 반환
    return NextResponse.json(payload?.data ?? payload);
  } catch (error) {
    console.error('[워크플로우 프록시] 조회 중 오류 발생:', error);
    return NextResponse.json(
      { error: error instanceof Error ? error.message : '워크플로우 조회 중 오류가 발생했습니다.' },
      { status: 500 }
    );
  }
}
