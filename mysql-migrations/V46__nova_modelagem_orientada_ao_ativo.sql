-- V46: Nova modelagem orientada ao ativo — espinha, fatos externos e cobertura.
-- Parte 6E do plano SIMP. Totalmente aditiva: nenhuma tabela existente é alterada
-- ou removida aqui (exceto opiniao_ia, explicitamente descontinuada).
-- Princípios: uma fonte/um grão/uma tabela; chave substituta na espinha,
-- chave natural no fato; resolução na escrita, nunca na leitura; um escritor
-- por tabela; nada derivado; extensão sem migration via atributos_json.

-- ============================================================
-- CAMADA 0 — Espinha do ativo
-- ============================================================

-- 0.1 Emissor — quem emite (companhia, fundo, Tesouro, estrangeiro)
CREATE TABLE IF NOT EXISTS emissor (
    emissor_id    BIGINT       NOT NULL AUTO_INCREMENT,
    tipo          VARCHAR(24)  NOT NULL,
    cnpj          CHAR(14)     NULL     COMMENT 'Somente dígitos; NULL para emissores estrangeiros sem CNPJ',
    nome          VARCHAR(200) NULL,
    atributos_json JSON        NULL     COMMENT 'Campos extras da fonte sem coluna própria',
    criado_em     DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_em DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (emissor_id),
    UNIQUE KEY uq_emissor_cnpj (cnpj),
    CONSTRAINT ck_emissor_tipo CHECK (tipo IN (
        'COMPANHIA', 'FUNDO_IMOBILIARIO', 'FUNDO_INDICE', 'ESTRANGEIRO', 'TESOURO'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='Quem emite o instrumento. Fonte autoritativa: FCA valor_mobiliario + cvm_cadastro.';

-- 0.2 Instrumento — O ATIVO (o que negocia na B3)
CREATE TABLE IF NOT EXISTS instrumento (
    instrumento_id         BIGINT       NOT NULL AUTO_INCREMENT,
    emissor_id             BIGINT       NOT NULL,
    codigo_negociacao      VARCHAR(12)  NOT NULL COMMENT 'PETR4, MXRF11, BOVA11, PETRA300',
    classe                 VARCHAR(16)  NOT NULL,
    isin                   VARCHAR(12)  NULL,
    data_inicio_negociacao DATE         NOT NULL,
    data_fim_negociacao    DATE         NULL     COMMENT 'NULL = ativo; preenchido resolve viés de sobrevivência',
    atributos_json         JSON         NULL,
    criado_em              DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    atualizado_em          DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (instrumento_id),
    UNIQUE KEY uq_instrumento (codigo_negociacao, data_inicio_negociacao),
    KEY idx_instrumento_emissor (emissor_id),
    KEY idx_instrumento_codigo (codigo_negociacao),
    CONSTRAINT fk_instrumento_emissor FOREIGN KEY (emissor_id) REFERENCES emissor (emissor_id),
    CONSTRAINT ck_instrumento_classe CHECK (classe IN (
        'ACAO', 'FII', 'ETF', 'BDR', 'OPCAO', 'TERMO', 'DIREITO'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='O ativo que negocia. Fonte autoritativa: FCA valor_mobiliario (17 anos em disco).';

-- 0.3 Instrumento identidade — histórico de código (mesmo código, donos diferentes ao longo do tempo)
CREATE TABLE IF NOT EXISTS instrumento_identidade (
    codigo_negociacao VARCHAR(12) NOT NULL,
    vigencia_inicio   DATE        NOT NULL,
    vigencia_fim      DATE        NULL COMMENT 'NULL = vigente',
    instrumento_id    BIGINT      NOT NULL,
    PRIMARY KEY (codigo_negociacao, vigencia_inicio),
    KEY idx_instrumento_identidade_id (instrumento_id),
    CONSTRAINT fk_instrumento_identidade FOREIGN KEY (instrumento_id) REFERENCES instrumento (instrumento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='Janela de vigência de um código de negociação. Resolve troca de dono do ticker.';

-- ============================================================
-- EXTENSÕES DE CLASSE (1:1 opcional com instrumento)
-- ============================================================

-- Ações
CREATE TABLE IF NOT EXISTS instrumento_acao (
    instrumento_id      BIGINT      NOT NULL,
    especie             VARCHAR(10) NULL COMMENT 'ON, PN, Units, etc.',
    segmento_listagem   VARCHAR(30) NULL COMMENT 'Novo Mercado, N1, N2, Bovespa Mais',
    free_float_pct      DECIMAL(5,2) NULL,
    atributos_json      JSON        NULL,
    PRIMARY KEY (instrumento_id),
    CONSTRAINT fk_instr_acao FOREIGN KEY (instrumento_id) REFERENCES instrumento (instrumento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- FIIs
CREATE TABLE IF NOT EXISTS instrumento_fii (
    instrumento_id    BIGINT       NOT NULL,
    segmento          VARCHAR(60)  NULL,
    gestor            VARCHAR(200) NULL,
    administrador     VARCHAR(200) NULL,
    atributos_json    JSON         NULL,
    PRIMARY KEY (instrumento_id),
    CONSTRAINT fk_instr_fii FOREIGN KEY (instrumento_id) REFERENCES instrumento (instrumento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ETFs
CREATE TABLE IF NOT EXISTS instrumento_etf (
    instrumento_id      BIGINT       NOT NULL,
    indice_referencia   VARCHAR(20)  NULL COMMENT 'IBOV, IFIX, S&P500, etc.',
    administrador       VARCHAR(200) NULL,
    atributos_json      JSON         NULL,
    PRIMARY KEY (instrumento_id),
    CONSTRAINT fk_instr_etf FOREIGN KEY (instrumento_id) REFERENCES instrumento (instrumento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- Opções (FK para o ativo-objeto — a única FK real entre instrumentos)
CREATE TABLE IF NOT EXISTS instrumento_opcao (
    instrumento_id         BIGINT      NOT NULL,
    instrumento_objeto_id  BIGINT      NULL COMMENT 'FK para o ativo subjacente; NULL quando não resolvido',
    tipo                   CHAR(1)     NULL COMMENT 'C=call, P=put',
    strike                 DECIMAL(14,4) NULL,
    vencimento             DATE        NULL,
    estilo                 VARCHAR(10) NULL COMMENT 'EUROPEIA, AMERICANA',
    atributos_json         JSON        NULL,
    PRIMARY KEY (instrumento_id),
    CONSTRAINT fk_instr_opcao FOREIGN KEY (instrumento_id) REFERENCES instrumento (instrumento_id),
    CONSTRAINT fk_instr_opcao_objeto FOREIGN KEY (instrumento_objeto_id) REFERENCES instrumento (instrumento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ============================================================
-- CAMADA 1A — Fato: negociação diária B3 (COTAHIST universal)
-- ============================================================
-- Substitui cotacao_b3_diaria, serie_historica, candle_diario, cotacao_atual,
-- historico_acoes, snapshot_fechamento_brapi, opcao_b3_diaria (575k FII/ETF),
-- negociacao_b3_diaria (V45 — só TPMERC não-010).
-- FIIs (codbdi=12), ETFs (codbdi=14), opções (tpmerc=070/080), termo (030),
-- fracionário (020) entram sem caso especial — são valores de coluna, não exceção.

CREATE TABLE IF NOT EXISTS b3_negociacao_diaria (
    instrumento_id        BIGINT        NOT NULL,
    codigo_negociacao     VARCHAR(12)   NOT NULL COMMENT 'Como veio no COTAHIST',
    data_pregao           DATE          NOT NULL,
    tpmerc                CHAR(3)       NOT NULL COMMENT '010=vista 020=frac 030=termo 070/080=opcao 012/013=leilao 017=exercicio',
    codbdi                CHAR(2)       NOT NULL COMMENT '02=acao 12=FII 14=ETF 35=BDR',
    especificacao         VARCHAR(10)   NULL     COMMENT 'ESPECI: carrega a marca ex (CI ER, etc.)',
    nome_resumido         VARCHAR(12)   NULL     COMMENT 'NOMRES: hoje pulado pelo leitor',
    moeda_referencia      CHAR(4)       NULL     COMMENT 'MODREF: discriminador de ativo em USD',
    abertura              DECIMAL(14,4) NULL,
    maxima                DECIMAL(14,4) NULL,
    minima                DECIMAL(14,4) NULL,
    fechamento            DECIMAL(14,4) NULL,
    preco_medio           DECIMAL(14,4) NULL,
    melhor_oferta_compra  DECIMAL(14,4) NULL,
    melhor_oferta_venda   DECIMAL(14,4) NULL,
    numero_negocios       INT           NULL,
    volume                BIGINT        NULL,
    volume_financeiro     DECIMAL(22,2) NULL,
    fator_cotacao         INT           NULL,
    preco_exercicio       DECIMAL(14,4) NULL     COMMENT 'PTOEXE: só derivativo',
    data_vencimento       DATE          NULL     COMMENT 'DATVEN',
    indice_correcao       CHAR(1)       NULL     COMMENT 'INDOPC',
    prazo_termo_dias      INT           NULL     COMMENT 'PRAZOT: hoje pulado; retorna para liquidez e alavancagem',
    distribuicao          SMALLINT      NULL     COMMENT 'DISMES: hoje pulado',
    isin                  VARCHAR(12)   NULL,
    criado_em             DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (instrumento_id, data_pregao, tpmerc, codbdi, prazo_termo_dias),
    KEY idx_b3neg_data (data_pregao),
    KEY idx_b3neg_codigo_data (codigo_negociacao, data_pregao),
    CONSTRAINT fk_b3neg_instrumento FOREIGN KEY (instrumento_id) REFERENCES instrumento (instrumento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='COTAHIST universal: todos os CODBDI e TPMERC. Escritor único: ETL (leitor_cotahist.py).';

-- ============================================================
-- CAMADA 1B — Série intraday (10 min ou outro intervalo)
-- ============================================================
-- Tabela separada da diária: fonte diferente (API REST), grão diferente,
-- retenção curta (90 dias). Escritor único: adaptador de cotação em tempo real.

CREATE TABLE IF NOT EXISTS b3_cotacao_intraday (
    instrumento_id    BIGINT        NOT NULL,
    codigo_negociacao VARCHAR(12)   NOT NULL COMMENT 'Como veio da fonte',
    instante          DATETIME(3)   NOT NULL COMMENT 'UTC, precisão de milissegundo',
    abertura          DECIMAL(14,4) NULL,
    maxima            DECIMAL(14,4) NULL,
    minima            DECIMAL(14,4) NULL,
    fechamento        DECIMAL(14,4) NULL,
    volume            BIGINT        NULL,
    volume_financeiro DECIMAL(22,2) NULL,
    numero_negocios   INT           NULL,
    fonte             VARCHAR(16)   NOT NULL COMMENT 'BRAPI | B3_FEED | ...',
    PRIMARY KEY (instrumento_id, instante, fonte),
    KEY idx_intraday_lookup (instrumento_id, instante),
    CONSTRAINT fk_intraday_instrumento FOREIGN KEY (instrumento_id) REFERENCES instrumento (instrumento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='Candles intraday. Retenção: 90 dias (rotina de limpeza diária). Fonte: DEC-INTRA-1.';

-- ============================================================
-- CAMADA 1C — Envelope CVM (resolve versionamento uma vez)
-- ============================================================
-- Toda tabela CVM que hoje repete CNPJ + data_referencia + versao
-- passa a pendurar aqui via documento_id.
-- data_recebimento (DT_RECEB) = quando a informação ficou pública
-- → backtest point-in-time correto.

CREATE TABLE IF NOT EXISTS cvm_documento (
    documento_id    BIGINT      NOT NULL AUTO_INCREMENT,
    emissor_id      BIGINT      NOT NULL,
    formulario      VARCHAR(8)  NOT NULL COMMENT 'DFP | ITR | FRE | FCA | IPE | VLMO | CDA',
    data_referencia DATE        NOT NULL,
    versao          SMALLINT    NOT NULL,
    data_recebimento DATE       NULL     COMMENT 'DT_RECEB: quando ficou público — point-in-time',
    vigente         BOOLEAN     NOT NULL DEFAULT TRUE COMMENT 'TRUE = maior versão desta (emissor, formulário, referência)',
    PRIMARY KEY (documento_id),
    UNIQUE KEY uq_cvm_documento (emissor_id, formulario, data_referencia, versao),
    KEY idx_cvm_doc_vigente (emissor_id, formulario, data_referencia, vigente),
    CONSTRAINT fk_cvm_doc_emissor FOREIGN KEY (emissor_id) REFERENCES emissor (emissor_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='Envelope CVM: versionamento resolvido aqui, filhos não repetem CNPJ/versão.';

-- DFP e ITR no formato longo que a CVM já entrega
CREATE TABLE IF NOT EXISTS cvm_conta_valor (
    id            BIGINT        NOT NULL AUTO_INCREMENT,
    documento_id  BIGINT        NOT NULL,
    demonstracao  VARCHAR(8)    NOT NULL COMMENT 'BPA BPP DRE DFC_MI DFC_MD DVA DMPL DRA',
    grupo         CHAR(3)       NOT NULL COMMENT 'con | ind',
    ordem_exerc   VARCHAR(10)   NOT NULL COMMENT 'ÚLTIMO | PENÚLTIMO — hoje metade descartada, agora guardada',
    cd_conta      VARCHAR(20)   NOT NULL,
    ds_conta      VARCHAR(200)  NULL,
    conta_fixa    BOOLEAN       NULL,
    coluna_df     VARCHAR(60)   NULL,
    escala        INT           NULL,
    vl_conta      DECIMAL(22,2) NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_cvm_conta (documento_id, demonstracao, grupo, ordem_exerc, cd_conta, coluna_df),
    KEY idx_cvm_conta_cd (documento_id, cd_conta),
    CONSTRAINT fk_cvm_conta_doc FOREIGN KEY (documento_id) REFERENCES cvm_documento (documento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='DFP/ITR no formato longo CVM. ordem_exerc PENÚLTIMO agora preservado.';

-- FRE: posição acionária
CREATE TABLE IF NOT EXISTS cvm_participacao_societaria (
    id              BIGINT        NOT NULL AUTO_INCREMENT,
    documento_id    BIGINT        NOT NULL,
    cpf_cnpj_socio  VARCHAR(20)   NULL,
    nome_socio      VARCHAR(200)  NULL,
    tipo_socio      VARCHAR(60)   NULL,
    data_ultima_alt DATE          NULL,
    num_acoes_on    DECIMAL(22,0) NULL,
    num_acoes_pn    DECIMAL(22,0) NULL,
    pct_acoes_on    DECIMAL(9,4)  NULL,
    pct_acoes_pn    DECIMAL(9,4)  NULL,
    pct_total       DECIMAL(9,4)  NULL,
    hash_linha      CHAR(64)      NOT NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_cvm_part_soc (documento_id, hash_linha),
    CONSTRAINT fk_cvm_part_soc_doc FOREIGN KEY (documento_id) REFERENCES cvm_documento (documento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- FRE: negociação de administradores e pessoas ligadas (substitui cvm_negociacao_administrador da V45)
-- Nota: a tabela cvm_negociacao_administrador da V45 segue existindo até migração dos leitores.
CREATE TABLE IF NOT EXISTS cvm_negociacao_insider (
    id                BIGINT        NOT NULL AUTO_INCREMENT,
    documento_id      BIGINT        NOT NULL,
    tipo_cargo        VARCHAR(120)  NULL,
    tipo_movimentacao VARCHAR(120)  NULL,
    tipo_operacao     VARCHAR(60)   NULL,
    tipo_ativo        VARCHAR(60)   NULL,
    data_movimentacao DATE          NULL,
    quantidade        DECIMAL(22,6) NULL,
    preco_unitario    DECIMAL(22,6) NULL,
    volume            DECIMAL(22,2) NULL,
    hash_linha        CHAR(64)      NOT NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_cvm_neg_insider (documento_id, hash_linha),
    KEY idx_cvm_neg_insider_mov (documento_id, data_movimentacao),
    CONSTRAINT fk_cvm_neg_insider_doc FOREIGN KEY (documento_id) REFERENCES cvm_documento (documento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='VLMO: negociação de insiders. Alfa: compra líquida por cargo em 3/6/12 meses.';

-- FRE: auditores (substitui cvm_auditor da V45 — coexistem até migração)
CREATE TABLE IF NOT EXISTS cvm_auditoria (
    id                         BIGINT       NOT NULL AUTO_INCREMENT,
    documento_id               BIGINT       NOT NULL,
    cnpj_auditor               CHAR(14)     NULL,
    auditor                    VARCHAR(200) NULL,
    data_inicio                DATE         NULL,
    data_fim                   DATE         NULL,
    justificativa_substituicao TEXT         NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_cvm_auditoria (documento_id, cnpj_auditor, data_inicio),
    CONSTRAINT fk_cvm_auditoria_doc FOREIGN KEY (documento_id) REFERENCES cvm_documento (documento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='Red flag de governança: troca de auditor com justificativa.';

-- IPE: eventos divulgados (fatos relevantes, comunicados)
CREATE TABLE IF NOT EXISTS cvm_evento_divulgado (
    id              BIGINT       NOT NULL AUTO_INCREMENT,
    emissor_id      BIGINT       NOT NULL,
    protocolo       VARCHAR(30)  NULL,
    data_entrega    DATE         NULL,
    categoria       VARCHAR(120) NULL,
    tipo            VARCHAR(120) NULL,
    descricao       TEXT         NULL,
    link_documento  VARCHAR(500) NULL,
    atributos_json  JSON         NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_cvm_evento (emissor_id, protocolo),
    KEY idx_cvm_evento_data (emissor_id, data_entrega),
    CONSTRAINT fk_cvm_evento_emissor FOREIGN KEY (emissor_id) REFERENCES emissor (emissor_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='IPE: fatos relevantes e comunicados. Escritor único: ETL.';

-- CDA: posição de fundos em ações (substitui fundo_posicao_acao da V45)
CREATE TABLE IF NOT EXISTS cvm_fundo_posicao (
    id              BIGINT        NOT NULL AUTO_INCREMENT,
    documento_id    BIGINT        NOT NULL,
    instrumento_id  BIGINT        NULL     COMMENT 'NULL quando código não resolve para instrumento conhecido',
    codigo_ativo    VARCHAR(12)   NOT NULL COMMENT 'Como veio no CDA',
    isin            VARCHAR(12)   NULL,
    quantidade      DECIMAL(22,6) NULL,
    valor_mercado   DECIMAL(22,2) NULL,
    pl_fundo        DECIMAL(22,2) NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_cvm_fundo_pos (documento_id, codigo_ativo),
    KEY idx_cvm_fundo_pos_instr (instrumento_id, documento_id),
    CONSTRAINT fk_cvm_fundo_pos_doc FOREIGN KEY (documento_id) REFERENCES cvm_documento (documento_id),
    CONSTRAINT fk_cvm_fundo_pos_instr FOREIGN KEY (instrumento_id) REFERENCES instrumento (instrumento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='CDA: posição mensal de fundos. Smart money, risco de aglomeração.';

-- ============================================================
-- CAMADA 1D — Outras fontes externas
-- ============================================================

-- Tesouro Direto (substitui titulo_publico_taxa da V45 com FK para emissor)
CREATE TABLE IF NOT EXISTS tesouro_taxa_diaria (
    id            BIGINT        NOT NULL AUTO_INCREMENT,
    emissor_id    BIGINT        NULL     COMMENT 'FK para o emissor Tesouro Nacional',
    tipo          VARCHAR(60)   NOT NULL COMMENT 'Tesouro Selic 2029, NTN-B 2035, etc.',
    vencimento    DATE          NOT NULL,
    data_base     DATE          NOT NULL,
    taxa_compra   DECIMAL(9,4)  NULL,
    taxa_venda    DECIMAL(9,4)  NULL,
    pu_compra     DECIMAL(16,6) NULL,
    pu_venda      DECIMAL(16,6) NULL,
    pu_base       DECIMAL(16,6) NULL,
    criado_em     DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    UNIQUE KEY uq_tesouro_taxa (tipo, vencimento, data_base),
    KEY idx_tesouro_taxa_data (data_base),
    CONSTRAINT fk_tesouro_emissor FOREIGN KEY (emissor_id) REFERENCES emissor (emissor_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='Taxas e PUs do Tesouro Direto. Taxa real por vencimento substitui CDI fixo no código.';

-- BCB séries temporais (BACEN SGS)
CREATE TABLE IF NOT EXISTS bacen_serie_valor (
    serie_codigo  INT           NOT NULL COMMENT 'Código SGS: 11 = Selic, 1 = CDI, 433 = IPCA, 10813 = PTAX, ...',
    data          DATE          NOT NULL,
    valor         DECIMAL(22,8) NULL,
    PRIMARY KEY (serie_codigo, data),
    KEY idx_bacen_serie_data (data)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='BCB SGS: séries macro (Selic, CDI, IPCA, PTAX, spread). Escritor único: ETL.';

-- IF.data BCB: indicadores trimestrais de bancos
-- (coexiste com banco_indicador_trimestral da V45 até migração dos leitores)
CREATE TABLE IF NOT EXISTS bacen_if_trimestral (
    id                       BIGINT        NOT NULL AUTO_INCREMENT,
    emissor_id               BIGINT        NULL     COMMENT 'FK para o emissor banco (via CNPJ)',
    cnpj                     CHAR(14)      NOT NULL,
    data_base                DATE          NOT NULL,
    basileia                 DECIMAL(9,4)  NULL,
    indice_capital_principal DECIMAL(9,4)  NULL,
    inadimplencia            DECIMAL(9,4)  NULL,
    roe                      DECIMAL(9,4)  NULL,
    ativo_total              DECIMAL(22,2) NULL,
    patrimonio_liquido       DECIMAL(22,2) NULL,
    carteira_credito         DECIMAL(22,2) NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_bacen_if (cnpj, data_base),
    CONSTRAINT fk_bacen_if_emissor FOREIGN KEY (emissor_id) REFERENCES emissor (emissor_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='IF.data BCB: Basileia, inadimplência, ROE por banco. P/VP × ROE é a régua bancária.';

-- ============================================================
-- COBERTURA — índice de "o que temos sobre este ativo"
-- ============================================================
-- Resposta direta sem varrer tabelas grandes:
-- "MXRF11 tem preço desde 2021 e nenhum fundamento"
-- Distingue "não se aplica" de "faltou dado" — essencial para FIIs.

CREATE TABLE IF NOT EXISTS instrumento_cobertura (
    instrumento_id  BIGINT      NOT NULL,
    dominio         VARCHAR(32) NOT NULL COMMENT 'PRECO | FUNDAMENTO | PROVENTO | INSIDER | FUNDO | GOVERNANCA | DIVIDA | OPCAO | REMUNERACAO',
    fonte           VARCHAR(24) NOT NULL COMMENT 'COTAHIST | CVM_DFP | CVM_FRE | CVM_VLMO | CDA | BRAPI | BCB | TESOURO',
    disponivel_de   DATE        NULL,
    disponivel_ate  DATE        NULL     COMMENT 'NULL = ainda disponível',
    observacoes     JSON        NULL,
    atualizado_em   DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (instrumento_id, dominio, fonte),
    CONSTRAINT fk_cobertura_instrumento FOREIGN KEY (instrumento_id) REFERENCES instrumento (instrumento_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
COMMENT='Índice de cobertura: o que existe sobre o ativo, em que domínio, de quando a quando.';

-- ============================================================
-- DROP: tabelas descontinuadas por decisão explícita
-- ============================================================

-- DEC-IA-PERSIST: toda interação com IA é realtime; nenhuma resposta de LLM
-- é persistida em banco. opiniao_ia passa a não existir.
DROP TABLE IF EXISTS opiniao_ia;
