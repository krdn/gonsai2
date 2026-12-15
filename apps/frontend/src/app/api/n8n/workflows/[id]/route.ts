/**
 * 워크플로우 상세 조회 프록시 라우트
 *
 * 프론트엔드 컨테이너에서 n8n 내부 네트워크를 분리하기 위해
 * 모든 요청을 식별자 화이트리스트 검증 후 인증·권한 검증이 적용된 백엔드 API(/api/workflows/:id)로 위임합니다.
 */

import { NextRequest, NextResponse } from 'next/server';

// 점 세그먼트(., ..), 슬래시(/), 퍼센트 인코딩(%) 등을 통한 경로 탐색을 원천 차단하는 화이트리스트
const WORKFLOW_ID_PATTERN = /^[A-Za-z0-9_-]{1,128}$/;
const BACKEND_TIMEOUT_MS = 15_000;

export async function GET(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await params;

    if (!id || !WORKFLOW_ID_PATTERN.test(id)) {
      return NextResponse.json(
        { error: '유효하지 않은 워크플로우 식별자 형식입니다.' },
        { status: 400 }
      );
    }

    // Docker 내부 네트워크(gonsai2-network) 또는 로컬 백엔드 URL 결정
    const backendBaseUrl = (
      process.env.BACKEND_INTERNAL_URL?.replace('/api/:path*', '') ||
      process.env.NEXT_PUBLIC_API_URL ||
      'http://localhost:3000'
    ).replace(/\/$/, '');

    // 호출자의 JWT 인증 헤더(Bearer 토큰·쿠키)만 백엔드로 전달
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

    const backendResponse = await fetch(`${backendBaseUrl}/api/workflows/${id}`, {
      method: 'GET',
      headers,
      signal: AbortSignal.timeout(BACKEND_TIMEOUT_MS),
    });

    const contentType = backendResponse.headers.get('content-type') || '';
    if (!backendResponse.ok) {
      let errorMessage = `백엔드 워크플로우 조회 오류 (${backendResponse.status})`;
      if (contentType.includes('application/json')) {
        try {
          const errorPayload = await backendResponse.json();
          errorMessage = errorPayload?.message || errorPayload?.error || errorMessage;
        } catch {
          // 비정상 JSON 응답 시 기본 상태 코드 메시지 유지
        }
      }
      return NextResponse.json({ error: errorMessage }, { status: backendResponse.status });
    }

    const payload = await backendResponse.json();
    // 기존 응답 호환성을 위해 data 필드가 래핑된 경우 언래핑하여 반환
    return NextResponse.json(payload?.data ?? payload);
  } catch (error) {
    console.error('[워크플로우 프록시] 조회 중 오류 발생:', error);
    return NextResponse.json(
      { error: '워크플로우 조회 중 서버 오류가 발생했습니다.' },
      { status: 500 }
    );
  }
}
