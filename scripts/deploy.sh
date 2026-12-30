#!/bin/bash

###############################################################################
# Gonsai2 Production Deployment Script
#
# Description: Automated deployment with safety checks and rollback capability
# Usage: ./scripts/deploy.sh [--skip-backup] [--skip-tests]
###############################################################################

set -e  # Exit on error

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Configuration
PROJECT_ROOT="/home/gon/projects/gonsai2"
BACKUP_DIR="$PROJECT_ROOT/backups"
LOG_FILE="$PROJECT_ROOT/logs/deploy-$(date +%Y%m%d_%H%M%S).log"

# Flags
SKIP_BACKUP=false
SKIP_TESTS=false

# Parse command line arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    --skip-backup)
      SKIP_BACKUP=true
      shift
      ;;
    --skip-tests)
      SKIP_TESTS=true
      shift
      ;;
    *)
      echo "Unknown option: $1"
      echo "Usage: $0 [--skip-backup] [--skip-tests]"
      exit 1
      ;;
  esac
done

# Create log directory if it doesn't exist
mkdir -p "$(dirname "$LOG_FILE")"

# Logging function
log() {
  echo -e "${GREEN}[$(date +'%Y-%m-%d %H:%M:%S')]${NC} $1" | tee -a "$LOG_FILE"
}

error() {
  echo -e "${RED}[$(date +'%Y-%m-%d %H:%M:%S')] ERROR:${NC} $1" | tee -a "$LOG_FILE"
}

warning() {
  echo -e "${YELLOW}[$(date +'%Y-%m-%d %H:%M:%S')] WARNING:${NC} $1" | tee -a "$LOG_FILE"
}

# Check if script is run from project root
if [ ! -f "$PROJECT_ROOT/package.json" ]; then
  error "Must be run from project root: $PROJECT_ROOT"
  exit 1
fi

# Check if .env files exist
if [ ! -f "$PROJECT_ROOT/apps/backend/.env" ]; then
  error "Backend .env file not found"
  exit 1
fi

if [ ! -f "$PROJECT_ROOT/apps/frontend/.env.local" ]; then
  warning "Frontend .env.local file not found, using defaults"
fi

log "🚀 Starting Gonsai2 deployment..."

# Step 1: Pre-deployment checks
log "📋 Running pre-deployment checks..."

# Node.js 최소 버전(major.minor.patch >= 20.19.0) 사전 검사 (PM2 기존 프로세스 중지·재기동 전 즉시 차단)
REQUIRED_NODE_VERSION="20.19.0"

check_node_min_version() {
  local required_raw="${1#v}"
  local report_err
  if declare -F error >/dev/null 2>&1; then
    report_err="error"
  else
    report_err="echo"
  fi

  if ! command -v node &> /dev/null; then
    "$report_err" "Node.js가 설치되어 있지 않습니다 (필수: v${required_raw} 이상)"
    return 1
  fi

  local current_raw
  if ! current_raw=$(node -v 2>/dev/null); then
    "$report_err" "Node.js 버전 조회(node -v)에 실패했습니다 (필수: v${required_raw} 이상)"
    return 1
  fi

  if [ -z "$current_raw" ] || [[ "$current_raw" == *$'\n'* ]]; then
    "$report_err" "Node.js 버전을 확인할 수 없습니다 (현재: ${current_raw:-빈 출력}, 필수: v${required_raw} 이상)"
    return 1
  fi

  local current_no_v="${current_raw#v}"
  local version_core="$current_no_v"
  if [[ "$current_no_v" == *+* ]]; then
    version_core="${current_no_v%%+*}"
    local build_meta="${current_no_v#*+}"
    if [[ ! "$build_meta" =~ ^[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*$ ]]; then
      "$report_err" "Node.js 빌드 메타데이터 형식이 올바르지 않습니다 (현재: ${current_raw}, 필수: v${required_raw} 이상)"
      return 1
    fi
  fi

  if [[ "$version_core" == *-* ]]; then
    "$report_err" "프리릴리스 Node.js 버전은 허용되지 않습니다 (현재: ${current_raw}, 필수 안정판: v${required_raw} 이상)"
    return 1
  fi

  if [[ ! "$version_core" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    "$report_err" "Node.js 버전을 확인할 수 없습니다 (현재: ${current_raw}, 필수: v${required_raw} 이상)"
    return 1
  fi
  local cur_major=$((10#${BASH_REMATCH[1]}))
  local cur_minor=$((10#${BASH_REMATCH[2]}))
  local cur_patch=$((10#${BASH_REMATCH[3]}))

  if [[ ! "$required_raw" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
    "$report_err" "요구 Node.js 버전 형식이 올바르지 않습니다: ${1}"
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

  "$report_err" "Node.js 버전은 v${required_raw} 이상이어야 합니다 (현재: ${current_raw})"
  return 1
}

if ! check_node_min_version "$REQUIRED_NODE_VERSION"; then
  exit 1
fi

# Check disk space (minimum 5GB)
AVAILABLE_SPACE=$(df -BG "$PROJECT_ROOT" | tail -1 | awk '{print $4}' | sed 's/G//')
if [ "$AVAILABLE_SPACE" -lt 5 ]; then
  error "Insufficient disk space. Need at least 5GB, available: ${AVAILABLE_SPACE}GB"
  exit 1
fi

# Check if MongoDB is running
if ! docker ps | grep -q gonsai2-mongodb; then
  error "MongoDB container is not running. Start it with: docker-compose up -d"
  exit 1
fi

log "✅ Pre-deployment checks passed"

# Step 2: Create backup (unless skipped)
if [ "$SKIP_BACKUP" = false ]; then
  log "💾 Creating backup..."

  mkdir -p "$BACKUP_DIR"
  BACKUP_FILE="$BACKUP_DIR/gonsai2_pre_deploy_$(date +%Y%m%d_%H%M%S).tar.gz"

  # Backup database
  docker exec gonsai2-mongodb mongodump \
    --uri="mongodb://superadmin:OTLStEurQnmblNqu4eFrgaKXULUOCctX@localhost:27017/gonsai2?authSource=admin" \
    --out=/tmp/backup 2>&1 | tee -a "$LOG_FILE"

  docker cp gonsai2-mongodb:/tmp/backup "$BACKUP_DIR/db_backup_tmp"

  # Create compressed backup
  tar -czf "$BACKUP_FILE" \
    -C "$BACKUP_DIR" db_backup_tmp \
    -C "$PROJECT_ROOT" apps/backend/dist \
    -C "$PROJECT_ROOT" apps/frontend/.next 2>&1 | tee -a "$LOG_FILE"

  # Cleanup
  rm -rf "$BACKUP_DIR/db_backup_tmp"
  docker exec gonsai2-mongodb rm -rf /tmp/backup

  log "✅ Backup created: $BACKUP_FILE"
else
  warning "⚠️  Skipping backup (--skip-backup flag)"
fi

# Step 3: Get current commit for rollback reference
CURRENT_COMMIT=$(git rev-parse HEAD)
log "📝 Current commit: $CURRENT_COMMIT"

# Step 4: Pull latest code
log "📥 Pulling latest changes from repository..."
git fetch origin
git pull origin main 2>&1 | tee -a "$LOG_FILE"

NEW_COMMIT=$(git rev-parse HEAD)
log "📝 New commit: $NEW_COMMIT"

if [ "$CURRENT_COMMIT" = "$NEW_COMMIT" ]; then
  log "ℹ️  No new changes to deploy"
  exit 0
fi

# 갱신된 package.json의 engines.node 하한 재검증 (추출 실패·누락·미지원 범위 시 fail-closed로 PM2 중지 전 즉시 차단)
extract_pulled_required_node() {
  local manifest_path="$1"
  local report_err="echo"
  if declare -F error >/dev/null 2>&1; then
    report_err="error"
  fi

  local extract_out
  if ! extract_out=$(node -e '
    const fs = require("fs");
    const p = process.argv[1];
    let pkg;
    try {
      pkg = JSON.parse(fs.readFileSync(p, "utf8"));
    } catch (err) {
      process.stderr.write("package.json 읽기 또는 JSON 파싱 실패 (" + p + "): " + (err && err.message ? err.message : String(err)) + "\n");
      process.exit(1);
    }
    if (!pkg || typeof pkg !== "object" || Array.isArray(pkg) || !pkg.engines || typeof pkg.engines.node !== "string") {
      process.stderr.write("package.json에 유효한 engines.node 문자열 선언이 없습니다 (" + p + ")\n");
      process.exit(1);
    }
    const raw = pkg.engines.node.trim();
    const m = raw.match(/^>=\s*(\d+\.\d+\.\d+)$/);
    if (!m) {
      process.stderr.write("지원하지 않는 engines.node 형식입니다: \"" + pkg.engines.node + "\" (>=major.minor.patch 형식만 허용)\n");
      process.exit(1);
    }
    process.stdout.write(m[1]);
  ' "$manifest_path" 2>&1); then
    "$report_err" "갱신된 Node.js 최소 버전 추출 실패: ${extract_out:-알 수 없는 오류}"
    return 1
  fi

  if [ -z "$extract_out" ]; then
    "$report_err" "갱신된 Node.js 최소 버전 추출 결과가 비어 있습니다 (${manifest_path})"
    return 1
  fi

  PULLED_REQUIRED_NODE="$extract_out"
  return 0
}

if ! extract_pulled_required_node "$PROJECT_ROOT/package.json"; then
  exit 1
fi
if ! check_node_min_version "$PULLED_REQUIRED_NODE"; then
  exit 1
fi

# Step 5: Install dependencies
log "📦 Installing dependencies..."
npm ci 2>&1 | tee -a "$LOG_FILE"

# Install backend dependencies
cd "$PROJECT_ROOT/apps/backend"
npm ci 2>&1 | tee -a "$LOG_FILE"

# Install frontend dependencies
cd "$PROJECT_ROOT/apps/frontend"
npm ci 2>&1 | tee -a "$LOG_FILE"

cd "$PROJECT_ROOT"
log "✅ Dependencies installed"

# Step 6: Run tests (unless skipped)
if [ "$SKIP_TESTS" = false ]; then
  log "🧪 Running tests..."

  # Backend tests
  cd "$PROJECT_ROOT/apps/backend"
  if npm run test 2>&1 | tee -a "$LOG_FILE"; then
    log "✅ Backend tests passed"
  else
    error "Backend tests failed"
    exit 1
  fi

  # Frontend tests (if configured)
  cd "$PROJECT_ROOT/apps/frontend"
  if [ -f "package.json" ] && grep -q '"test"' package.json; then
    if npm run test 2>&1 | tee -a "$LOG_FILE"; then
      log "✅ Frontend tests passed"
    else
      error "Frontend tests failed"
      exit 1
    fi
  else
    warning "Frontend tests not configured, skipping"
  fi

  cd "$PROJECT_ROOT"
else
  warning "⚠️  Skipping tests (--skip-tests flag)"
fi

# Step 7: Build applications
log "🔨 Building applications..."

# Build backend
cd "$PROJECT_ROOT/apps/backend"
npm run build 2>&1 | tee -a "$LOG_FILE"
log "✅ Backend build complete"

# Build frontend
cd "$PROJECT_ROOT/apps/frontend"
npm run build 2>&1 | tee -a "$LOG_FILE"
log "✅ Frontend build complete"

cd "$PROJECT_ROOT"

# Step 8: Run database migrations (if any)
log "🗄️  Running database migrations..."
cd "$PROJECT_ROOT/apps/backend"

if [ -f "scripts/migrate.js" ]; then
  MONGODB_URI="mongodb://superadmin:OTLStEurQnmblNqu4eFrgaKXULUOCctX@localhost:27017/gonsai2?authSource=admin" \
    node scripts/migrate.js 2>&1 | tee -a "$LOG_FILE"
  log "✅ Migrations complete"
else
  log "ℹ️  No migration script found, skipping"
fi

cd "$PROJECT_ROOT"

# Step 9: Restart services
log "🔄 Restarting services..."

# Check if PM2 is running
if command -v pm2 &> /dev/null; then
  # Stop old processes
  pm2 stop gonsai2-backend gonsai2-frontend 2>&1 | tee -a "$LOG_FILE" || true

  # Start backend with PM2
  cd "$PROJECT_ROOT/apps/backend"
  pm2 start ecosystem.config.js --env production 2>&1 | tee -a "$LOG_FILE"

  # Start frontend with PM2
  cd "$PROJECT_ROOT/apps/frontend"
  pm2 start npm --name "gonsai2-frontend" -- start 2>&1 | tee -a "$LOG_FILE"

  # Save PM2 configuration
  pm2 save 2>&1 | tee -a "$LOG_FILE"

  log "✅ Services restarted with PM2"
else
  warning "PM2 not found, please restart services manually"
fi

cd "$PROJECT_ROOT"

# Step 10: Health check
log "🏥 Running health checks..."
sleep 5  # Wait for services to start

# Check backend health
BACKEND_HEALTH=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:3000/health || echo "000")
if [ "$BACKEND_HEALTH" = "200" ]; then
  log "✅ Backend health check passed"
else
  error "Backend health check failed (HTTP $BACKEND_HEALTH)"
  error "Check logs: pm2 logs gonsai2-backend"
  exit 1
fi

# Check frontend health
FRONTEND_HEALTH=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:3002/api/health || echo "000")
if [ "$FRONTEND_HEALTH" = "200" ]; then
  log "✅ Frontend health check passed"
else
  warning "Frontend health check failed (HTTP $FRONTEND_HEALTH)"
  warning "Check logs: pm2 logs gonsai2-frontend"
fi

# Step 11: Cleanup old backups (keep last 30 days)
log "🧹 Cleaning up old backups..."
find "$BACKUP_DIR" -name "gonsai2_pre_deploy_*.tar.gz" -mtime +30 -delete 2>&1 | tee -a "$LOG_FILE"
log "✅ Cleanup complete"

# Step 12: Deployment summary
log ""
log "=========================================="
log "✅ Deployment completed successfully!"
log "=========================================="
log ""
log "📊 Deployment Summary:"
log "  - Previous commit: $CURRENT_COMMIT"
log "  - New commit: $NEW_COMMIT"
log "  - Backup: $BACKUP_FILE"
log "  - Log file: $LOG_FILE"
log ""
log "🔍 Verify deployment:"
log "  - Backend: http://localhost:3000/health"
log "  - Frontend: http://localhost:3002"
log "  - API Docs: http://localhost:3000/api-docs"
log ""
log "📝 Check logs:"
log "  - pm2 logs gonsai2-backend"
log "  - pm2 logs gonsai2-frontend"
log ""
log "⏪ Rollback (if needed):"
log "  - ./scripts/rollback.sh $CURRENT_COMMIT"
log ""
