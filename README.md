# Scalability Test — Factory/Orchestrator vs Diamond (EIP-2535)

Projeto de pesquisa comparativa que analisa as restrições de escalabilidade e implantação de dois padrões arquiteturais para smart contracts Ethereum: **Factory/Orchestrator (Monolítico)** e **Diamond (EIP-2535)**.

O objetivo central é demonstrar como a restrição de tamanho de bytecode do EIP-170 (limite de 24 KB por contrato) impacta o padrão monolítico e como o padrão Diamond contorna esse problema via modularização em facets.

---

## Arquiteturas comparadas

### Factory/Orchestrator (Monolítico)

Um contrato mestre (`MasterContract`) que implanta e orquestra 7 contratos filhos, um por fase do ciclo de vida do processo. O `MasterContract` embute o bytecode de criação de todos os filhos, o que faz com que seu bytecode **exceda o limite de 24.576 bytes do EIP-170** e impossibilite sua implantação em redes reais.

### Diamond (EIP-2535)

Um proxy central (`Diamond`) que delega chamadas para 12 contratos separados (facets), cada um responsável por uma parte da lógica. Todos os componentes ficam abaixo do limite do EIP-170. Permite atualização de lógica sem mudança de endereço.

---

## Estrutura do projeto

```
scalability-test/
├── contracts/
│   ├── diamond/
│   │   ├── Diamond.sol                  # Contrato proxy principal
│   │   ├── DiamondCutFacet.sol          # Gerenciamento de upgrades
│   │   ├── DiamondInit.sol              # Inicialização
│   │   ├── DiamondLoupeFacet.sol        # Introspecção (EIP-2535)
│   │   ├── facets/
│   │   │   ├── RegistrationFacet.sol    # Fase 1 — Registro
│   │   │   ├── SubmissionFacet.sol      # Fase 2 — Submissão
│   │   │   ├── EvaluationFacet.sol      # Fase 3 — Avaliação
│   │   │   ├── ApprovalFacet.sol        # Fase 4 — Aprovação
│   │   │   ├── ExecutionFacet.sol       # Fase 5 — Execução
│   │   │   ├── MonitoringFacet.sol      # Fase 6 — Monitoramento
│   │   │   ├── ClosureFacet.sol         # Fase 7 — Encerramento
│   │   │   └── StateManagementFacet.sol # Gestão de estado global
│   │   ├── interfaces/
│   │   │   ├── IDiamondCut.sol
│   │   │   ├── IDiamondLoupe.sol
│   │   │   └── IERC165.sol
│   │   └── libraries/
│   │       ├── LibDiamond.sol           # Lógica central do Diamond
│   │       └── LibAppStorage.sol        # Storage compartilhado entre facets
│   │
│   ├── monolithic/
│   │   ├── MasterContract.sol           # Orquestrador (excede EIP-170)
│   │   └── children/
│   │       ├── RegistrationChild.sol
│   │       ├── SubmissionChild.sol
│   │       ├── EvaluationChild.sol
│   │       ├── ApprovalChild.sol
│   │       ├── ExecutionChild.sol
│   │       ├── MonitoringChild.sol
│   │       └── ClosureChild.sol
│   │
│   └── shared/
│       ├── Types.sol                    # Enums e structs compartilhados
│       └── IPhaseContract.sol           # Interface comum das fases
│
├── scripts/
│   ├── deploy-diamond.ts               # Deploy completo do Diamond
│   ├── deploy-monolithic.ts            # Demonstra falha do monolítico
│   └── measure-metrics.ts             # Coleta métricas comparativas
│
└── test/
    ├── diamond.test.ts                 # Integração completa do Diamond
    ├── monolithic.test.ts              # Análise de bytecode e falha de deploy
    └── comparative-metrics.test.ts     # Comparação lado a lado das métricas
```

---

## Pré-requisitos

- Node.js >= 18
- npm >= 9

```bash
npm install
```

---

## Comandos disponíveis

| Comando | Descrição |
|---|---|
| `npm run compile` | Compila todos os contratos e exibe tamanhos |
| `npm test` | Executa todos os testes com relatório de gas |
| `npm run size` | Exibe tamanho de bytecode de cada contrato |
| `npm run deploy:diamond` | Implanta o Diamond com todos os facets |
| `npm run deploy:monolithic` | Tenta implantar o monolítico (falha esperada) |
| `npm run metrics` | Gera `metrics-output.json` com métricas completas |

Para ativar o relatório de gas nos testes:

```bash
REPORT_GAS=true npm test
```

---

## Scripts de teste

### `test/comparative-metrics.test.ts`

**Propósito**: Comparação lado a lado das duas arquiteturas em bytecode, gas e complexidade de deploy.

**O que testa**:

- **Bytecode Size Comparison** — Lê os artefatos compilados e reporta o tamanho de cada contrato. O `MasterContract` aparece como não-implantável (excede 24 KB); todos os componentes Diamond estão em conformidade com o EIP-170.
- **Gas Consumption Comparison** — Implanta o stack completo do Diamond e mede o gas de cada transação: DiamondCutFacet, proxy Diamond, 9 facets, DiamondInit e a transação `diamondCut`.
- **Deployment Complexity Comparison** — Tabela resumo comparando número de contratos compilados, transações de deploy, conformidade com EIP-170 e estratégia de upgrade.

```bash
npm test -- --grep "Comparative Metrics"
```

---

### `test/diamond.test.ts`

**Propósito**: Teste de integração completo do Diamond percorrendo todas as 7 fases do ciclo de vida.

**O que testa**:

1. **Deployment Verification** — Implanta DiamondCutFacet → Diamond → 9 facets → DiamondInit, executa `diamondCut` e verifica que 10 facets estão registrados.
2. **Phase 1 — Registration** — `registerParticipant()` para os papéis de avaliador e executor; verifica contagem de participantes.
3. **Phase 2 — Submission** — Transição de estado, configuração de prazo e submissão de documento com hash de conteúdo.
4. **Phase 3 — Evaluation** — Configuração de critérios, adição de critérios "Quality" e "Relevance", submissão de avaliação com notas `[85, 90]`.
5. **Phase 4 — Approval** — Configuração de votação, início de rodada, emissão de voto, finalização da rodada e verificação da decisão.
6. **Phase 5 — Execution** — Configuração de parâmetros de milestone e orçamento, criação de milestone com datas e valores.
7. **Phase 6 — Monitoring** — Configuração de snapshots e alertas, registro de KPI "Completion Rate".
8. **Phase 7 — Closure** — Transição final de estado para encerramento.
9. **Global Process Verification** — `getProcessSummary()` confirma 3 participantes, 1 documento, 1 avaliação.

```bash
npm test -- --grep "Diamond Architecture"
```

---

### `test/monolithic.test.ts`

**Propósito**: Demonstrar a restrição do EIP-170 no padrão monolítico.

**O que testa**:

- **Bytecode Size Analysis** — Lê o bytecode do `MasterContract` dos artefatos, reporta tamanho e percentual excedente em relação ao limite de 24.576 bytes. Confirma que os 7 filhos individualmente estão dentro do limite.
- **Architecture Verification** — Confirma que todos os 8 artefatos existem e que o padrão de deploy (master cria filhos via `new`) está presente no bytecode.
- **Deployment Failure Test** — Tenta `MasterContract.deploy()` e captura a falha esperada causada pelo EIP-170.
- **Init Bytecode Analysis** — Reporta o tamanho do bytecode de criação (inclui bytecodes dos filhos embutidos) e explica a razão do tamanho elevado.

```bash
npm test -- --grep "Monolithic Architecture"
```

---

## Scripts de deploy

### `scripts/deploy-diamond.ts`

Implanta o sistema Diamond completo em sequência:

1. DiamondCutFacet
2. Proxy Diamond (recebe endereço do owner e do DiamondCutFacet)
3. 9 facets (Loupe, Registration, Submission, Evaluation, Approval, Execution, Monitoring, Closure, StateManagement)
4. DiamondInit
5. Transação `diamondCut` para registrar todos os facets e inicializar

Exibe endereços, gas individual e totais ao final.

```bash
npm run deploy:diamond
```

---

### `scripts/deploy-monolithic.ts`

Demonstra a impossibilidade de implantação do `MasterContract`:

1. Lê o bytecode do artefato compilado
2. Reporta tamanho vs. limite do EIP-170
3. Tenta o deploy e captura o erro esperado

```bash
npm run deploy:monolithic
```

---

### `scripts/measure-metrics.ts`

Coleta métricas completas para uso em pesquisa:

1. Métricas do monolítico: bytecode do master e filhos, tentativa de deploy e gas
2. Métricas do Diamond: deploy de todos os 12 contratos com gas individual
3. Tabela comparativa resumida
4. Grava tudo em `metrics-output.json`

```bash
npm run metrics
```

O arquivo `metrics-output.json` gerado contém:

```json
{
  "timestamp": "...",
  "compiler": "solc 0.8.24",
  "optimizer": { "enabled": true, "runs": 200, "viaIR": true },
  "eip170Limit": 24576,
  "monolithic": { ... },
  "diamond": { ... }
}
```

---

## Principais conclusões

| Critério | Monolítico (Factory/Orchestrator) | Diamond (EIP-2535) |
|---|---|---|
| Contratos compilados | 8 | 12 |
| Conformidade EIP-170 | **Não** (master excede 24 KB) | Sim (todos abaixo de 24 KB) |
| Implantável em mainnet | **Não** | Sim |
| Transações de deploy | 1 (falha) | 13+ |
| Estratégia de upgrade | Redeploy completo | Troca de facet (sem mudança de endereço) |
| Continuidade de estado | Perdida no upgrade | Mantida via proxy |

---

## Configuração do compilador

`hardhat.config.ts` usa Solidity 0.8.24 com otimizador habilitado (200 runs, `viaIR: true`). O plugin `hardhat-contract-sizer` exibe os tamanhos de bytecode automaticamente ao compilar.
