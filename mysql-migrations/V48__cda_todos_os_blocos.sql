-- V48: estender cvm_fundo_posicao para todos os 8 blocos CDA.
--
-- BLC_1  Títulos Públicos SELIC
-- BLC_2  Cotas de Fundos de Investimento
-- BLC_3  Swap
-- BLC_4  Demais ativos codificados (B3/ISIN) — já implementado
-- BLC_5  Depósitos a prazo e outros títulos de IF
-- BLC_6  Títulos do agronegócio e de crédito privado
-- BLC_7  Investimento no exterior
-- BLC_8  Demais ativos não codificados
--
-- Estratégia:
--   • codigo_ativo cresce para VARCHAR(100) — BLC_7/8 usam nome livre
--   • bloco TINYINT identifica a origem
--   • cnpj_contraparte consolida CNPJ_FUNDO_INVEST (BLC_2), CNPJ_CONTRA (BLC_3),
--     CNPJ_IF (BLC_5), CNPJ_EMISSOR (BLC_6)
--   • data_vencimento cobre BLC_1/3/5/6
--   • tipo_ativo cobre a classificação de BLC_1/3/5/6/7/8
--   • atributos_json acolhe campos específicos sem coluna própria (ainda)
--   • emissor.tipo ganha 'FUNDO' para fundos genéricos (não FII/ETF)

-- ── 1. Ajustes em emissor.tipo ────────────────────────────────────────────────
-- Adiciona FUNDO (fundos genéricos de CDA sem categoria específica)
ALTER TABLE emissor
    DROP CHECK ck_emissor_tipo;

ALTER TABLE emissor
    ADD CONSTRAINT ck_emissor_tipo CHECK (tipo IN (
        'COMPANHIA', 'FUNDO', 'FUNDO_IMOBILIARIO', 'FUNDO_INDICE',
        'ESTRANGEIRO', 'TESOURO'));

-- ── 2. Estender cvm_fundo_posicao ─────────────────────────────────────────────
ALTER TABLE cvm_fundo_posicao
    -- identificador do bloco de origem
    ADD COLUMN bloco            TINYINT      NOT NULL DEFAULT 4
                                COMMENT '1=TítPúb 2=Cotas 3=Swap 4=CodifB3 5=DepPrazo 6=CréPriv 7=Exterior 8=NãoCodif'
                                AFTER documento_id,

    -- codigo_ativo precisa ser mais largo para nomes livres (BLC_7/8)
    MODIFY COLUMN codigo_ativo  VARCHAR(100) NOT NULL
                                COMMENT 'BLC_4: CD_ATIVO; BLC_1: tipo_titulo+venc; BLC_2: CNPJ fundo investido; BLC_3: CNPJ_CONTRA+lado; BLC_5: CNPJ_IF+tipo; BLC_6: CNPJ_EMISSOR+tipo; BLC_7/8: NM_ATIVO',

    -- contraparte/emissor secundário presente em 4 dos 8 blocos
    ADD COLUMN cnpj_contraparte CHAR(14)     NULL
                                COMMENT 'BLC_2: CNPJ_FUNDO_INVEST; BLC_3: CNPJ_CONTRA; BLC_5: CNPJ_IF; BLC_6: CNPJ_EMISSOR'
                                AFTER isin,

    -- vencimento presente em BLC_1/3/5/6
    ADD COLUMN data_vencimento  DATE         NULL
                                COMMENT 'BLC_1/3/5/6: vencimento do título ou contrato'
                                AFTER cnpj_contraparte,

    -- classificação do ativo (BLC_1/3/5/6/7/8)
    ADD COLUMN tipo_ativo       VARCHAR(60)  NULL
                                COMMENT 'BLC_1: TP_TITPUB; BLC_3: TP_ATIVO; BLC_5: TP_APLIC; BLC_6: TP_ATIVO; BLC_7/8: TP_ATIVO'
                                AFTER data_vencimento,

    -- campos extras sem coluna estrutural ainda
    ADD COLUMN atributos_json   JSON         NULL
                                COMMENT 'Campos de cada bloco ainda sem coluna própria (indexador swap, país, taxa, etc.)'
                                AFTER tipo_ativo;

-- ── 3. Recriar a unique key incluindo bloco ───────────────────────────────────
ALTER TABLE cvm_fundo_posicao
    DROP INDEX uq_cvm_fundo_pos,
    ADD UNIQUE KEY uq_cvm_fundo_pos (documento_id, bloco, codigo_ativo);

-- ── 4. Índice de apoio para consultas por contraparte ─────────────────────────
ALTER TABLE cvm_fundo_posicao
    ADD INDEX idx_cvm_fundo_pos_cpart (cnpj_contraparte, documento_id),
    ADD INDEX idx_cvm_fundo_pos_bloco (bloco, documento_id);
