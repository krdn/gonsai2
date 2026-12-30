#!/bin/bash

###############################################################################
# Test Setup Script
#
# 테스트 환경 초기화 스크립트
###############################################################################

set -e

echo "🧪 Setting up test environment for gonsai2..."

# 색상 정의
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# 1. 의존성 확인 (Node.js major.minor.patch >= 20.19.0 필수)
REQUIRED_NODE_VERSION="20.19.0"
echo -e "${YELLOW}📦 Checking dependencies...${NC}"
if ! command -v node &> /dev/null; then
    echo -e "${RED}❌ Node.js가 설치되어 있지 않습니다. Node.js v${REQUIRED_NODE_VERSION} 이상을 설치해 주세요.${NC}"
    exit 1
fi

check_node_min_version() {
    local current_raw="$1"
    local required_raw="${2#v}"

    if [ -z "$current_raw" ] || [[ "$current_raw" == *$'\n'* ]]; then
        return 1
    fi

    local current_no_v="${current_raw#v}"
    local version_core="$current_no_v"
    if [[ "$current_no_v" == *+* ]]; then
        version_core="${current_no_v%%+*}"
        local build_meta="${current_no_v#*+}"
        if [[ ! "$build_meta" =~ ^[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*$ ]]; then
            return 1
        fi
    fi

    if [[ "$version_core" == *-* ]]; then
        return 1
    fi

    if [[ ! "$version_core" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
        return 1
    fi
    local cur_major=$((10#${BASH_REMATCH[1]}))
    local cur_minor=$((10#${BASH_REMATCH[2]}))
    local cur_patch=$((10#${BASH_REMATCH[3]}))

    if [[ ! "$required_raw" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
        return 1
    fi
    local req_major=$((10#${BASH_REMATCH[1]}))
    local req_minor=$((10#${BASH_REMATCH[2]}))
    local req_patch=$((10#${BASH_REMATCH[3]}))

    if (( cur_major > req_major )) || \
       (( cur_major == req_major && cur_minor > req_minor )) || \
       (( cur_major == req_major && cur_minor == req_minor && cur_patch >= req_patch )); then
        return 0
    fi
    return 1
}

if ! CURRENT_NODE_VERSION=$(node -v 2>/dev/null); then
    echo -e "${RED}❌ Node.js 버전 조회(node -v)에 실패했습니다. 필수: v${REQUIRED_NODE_VERSION} 이상${NC}"
    exit 1
fi
if ! check_node_min_version "$CURRENT_NODE_VERSION" "$REQUIRED_NODE_VERSION"; then
    echo -e "${RED}❌ Node.js 버전은 안정판 v${REQUIRED_NODE_VERSION} 이상이어야 합니다. 현재: ${CURRENT_NODE_VERSION:-알 수 없음}${NC}"
    exit 1
fi

echo -e "${GREEN}✅ Node.js ${CURRENT_NODE_VERSION} detected (>= v${REQUIRED_NODE_VERSION})${NC}"

# 2. npm 패키지 설치
echo -e "${YELLOW}📥 Installing npm packages...${NC}"
npm install

# 3. Husky 설정
echo -e "${YELLOW}🐕 Setting up Husky git hooks...${NC}"
npx husky install
chmod +x .husky/pre-commit

# 4. Cypress 설치
echo -e "${YELLOW}🌲 Installing Cypress...${NC}"
npx cypress install

# 5. 테스트 디렉토리 생성
echo -e "${YELLOW}📁 Creating test directories...${NC}"
mkdir -p tests/integration
mkdir -p tests/e2e/fixtures
mkdir -p tests/e2e/screenshots
mkdir -p tests/e2e/videos
mkdir -p tests/utils
mkdir -p coverage

# 6. 환경 변수 확인
echo -e "${YELLOW}🔐 Checking environment variables...${NC}"
if [ ! -f ".env" ]; then
    echo -e "${YELLOW}⚠️  .env file not found. Creating from .env.example...${NC}"
    if [ -f ".env.example" ]; then
        cp .env.example .env
        echo -e "${GREEN}✅ .env file created. Please update with your credentials.${NC}"
    else
        echo -e "${RED}❌ .env.example not found. Please create .env manually.${NC}"
    fi
else
    echo -e "${GREEN}✅ .env file exists${NC}"
fi

# 7. Jest 캐시 초기화
echo -e "${YELLOW}🗑️  Clearing Jest cache...${NC}"
npm test -- --clearCache 2>/dev/null || true

# 8. 간단한 테스트 실행 (설정 검증)
echo -e "${YELLOW}🧪 Running quick test verification...${NC}"
if npm run test:unit -- --passWithNoTests --silent 2>/dev/null; then
    echo -e "${GREEN}✅ Test configuration is valid${NC}"
else
    echo -e "${RED}❌ Test configuration has issues. Please check jest.config.js${NC}"
fi

# 9. 완료 메시지
echo ""
echo -e "${GREEN}╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║  🎉 Test environment setup completed successfully!      ║${NC}"
echo -e "${GREEN}╚══════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${YELLOW}Next steps:${NC}"
echo "  1. Update .env file with your credentials"
echo "  2. Run tests: npm test"
echo "  3. Run with coverage: npm run test:coverage"
echo "  4. Open Cypress: npm run test:e2e:open"
echo ""
echo -e "${YELLOW}Available test commands:${NC}"
echo "  npm test              - Run all tests"
echo "  npm run test:unit     - Run unit tests"
echo "  npm run test:integration - Run integration tests"
echo "  npm run test:e2e      - Run E2E tests (headless)"
echo "  npm run test:watch    - Run tests in watch mode"
echo "  npm run test:coverage - Generate coverage report"
echo ""
echo -e "${YELLOW}Documentation:${NC}"
echo "  - TESTING_GUIDE.md    - Comprehensive testing guide"
echo "  - README.md           - Project documentation"
echo ""
