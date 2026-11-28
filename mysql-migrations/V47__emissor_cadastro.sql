-- V47: tabela emissor_cadastro
-- Retrato atual de cad_cia_aberta.csv (CVM Cadastro).
-- Arquivo versionless: um único download atualiza o retrato inteiro.
-- Chave primária é o emissor_id (1:1 com emissor).

CREATE TABLE IF NOT EXISTS emissor_cadastro (
    emissor_id          BIGINT          NOT NULL,
    codigo_cvm          VARCHAR(10)     NULL,
    denominacao         VARCHAR(200)    NULL,
    situacao            VARCHAR(40)     NULL,
    data_situacao       DATE            NULL,
    data_cancelamento   DATE            NULL,
    motivo_cancelamento VARCHAR(200)    NULL,
    setor_cvm           VARCHAR(120)    NULL,
    situacao_emissor    VARCHAR(60)     NULL,
    controle_acionario  VARCHAR(40)     NULL,
    cnpj_auditor        VARCHAR(14)     NULL,
    auditor             VARCHAR(200)    NULL,
    data_inicio_auditor DATE            NULL,
    atualizado_em       DATETIME        NOT NULL DEFAULT CURRENT_TIMESTAMP
                                        ON UPDATE CURRENT_TIMESTAMP,

    PRIMARY KEY (emissor_id),
    CONSTRAINT fk_emissorcad_emissor
        FOREIGN KEY (emissor_id) REFERENCES emissor (emissor_id)
        ON DELETE CASCADE,

    INDEX idx_emissorcad_codigocvm (codigo_cvm),
    INDEX idx_emissorcad_situacao  (situacao)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
  COMMENT='Retrato atual do cadastro CVM de companhias abertas (cad_cia_aberta.csv).';
