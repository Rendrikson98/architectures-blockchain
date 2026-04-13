# =============================================================================
# Dockerfile — Scalability Test Environment
# Solidity Smart Contract Architectural Comparison
# Monolithic Master Contract Pattern vs Diamond Pattern (EIP-2535)
# =============================================================================

FROM node:18-alpine AS base

# Install build dependencies for native modules (node-gyp)
RUN apk add --no-cache python3 make g++

WORKDIR /app

# Copy dependency manifests first (leverage Docker layer caching)
COPY package.json package-lock.json ./

# Install all dependencies (including devDependencies for Hardhat)
RUN npm ci

# Copy project source files
COPY hardhat.config.ts tsconfig.json ./
COPY contracts/ contracts/
COPY scripts/ scripts/
COPY test/ test/

# =============================================================================
# Stage: compile — Compile Solidity contracts and report sizes
# =============================================================================
FROM base AS compile

RUN npx hardhat compile

# =============================================================================
# Stage: test — Run full test suite with gas reporting
# =============================================================================
FROM compile AS test

# Enable gas reporter output
ENV REPORT_GAS=true

# Run all tests and output metrics
CMD ["sh", "-c", "npx hardhat test && echo '---' && npx hardhat run scripts/measure-metrics.ts"]

# =============================================================================
# Stage: metrics — Only collect metrics (no interactive tests)
# =============================================================================
FROM compile AS metrics

CMD ["npx", "hardhat", "run", "scripts/measure-metrics.ts"]
