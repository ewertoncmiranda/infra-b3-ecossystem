-- V49: Ajustes para suporte completo a IF.data todos os segmentos e
--      atributos_json em emissor_cadastro.
--
-- 1. bacen_if_trimestral: adiciona coluna segmento e recria a unique key
--    para acomodar múltiplos segmentos por CNPJ+data_base.
--
-- 2. emissor_cadastro: adiciona atributos_json para campos extras do CSV
--    cad_cia_aberta (CATEG_REG, DT_CONST, DT_REG, DENOM_COMERC).

-- ── 1. bacen_if_trimestral ────────────────────────────────────────────────────

ALTER TABLE bacen_if_trimestral
    ADD COLUMN segmento TINYINT NULL
        COMMENT '1=BancoComercial 2=BancoInvestimento 3=BancoCambio 4=Consorcio 5=Cooperativa 6=Pagamento 7=Financeira 8=CVM 9=Leasing 10=Hipoteca 11=Fomento 12=Desenvolvimento'
        AFTER cnpj;

-- Remove a unique key antiga (cnpj, data_base) — não cobre segmento
ALTER TABLE bacen_if_trimestral
    DROP INDEX uq_bacen_if;

-- Nova unique key incluindo segmento
ALTER TABLE bacen_if_trimestral
    ADD UNIQUE KEY uq_bacen_if (cnpj, data_base, segmento);

-- ── 2. emissor_cadastro ───────────────────────────────────────────────────────

ALTER TABLE emissor_cadastro
    ADD COLUMN atributos_json JSON NULL
        COMMENT 'Campos extras do CSV cad_cia_aberta: CATEG_REG, DT_CONST, DT_REG, DENOM_COMERC'
        AFTER data_inicio_auditor;
