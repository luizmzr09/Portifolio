-- BIBLIOTECA SIMPLES
-- Projeto para praticar MySQL e depois conectar a um site.
-- Recomendado: MySQL 8.0.16 ou superior.
-- Execute este arquivo uma vez no MySQL Workbench.
-- Nao apaga os bancos biblioteca_virtual ou biblioteca_portfolio.

CREATE DATABASE biblioteca_simples
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;

USE biblioteca_simples;

-- 1. Usuarios: pessoas que se cadastram no futuro site.
-- A senha deve chegar aqui como hash criado pelo backend, nunca em texto puro.
CREATE TABLE tb_usuarios (
    id_usuario INT AUTO_INCREMENT PRIMARY KEY,
    nome VARCHAR(100) NOT NULL,
    email VARCHAR(150) NOT NULL UNIQUE,
    senha_hash VARCHAR(255) NOT NULL,
    tipo ENUM('leitor', 'admin') NOT NULL DEFAULT 'leitor',
    criado_em DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

-- 2. Livros: dados do catalogo e quantidade de exemplares.
CREATE TABLE tb_livros (
    id_livro INT AUTO_INCREMENT PRIMARY KEY,
    titulo VARCHAR(150) NOT NULL,
    autor VARCHAR(100) NOT NULL,
    categoria VARCHAR(60),
    ano_publicacao SMALLINT,
    descricao TEXT,
    capa_url VARCHAR(255),
    quantidade INT NOT NULL DEFAULT 1,
    disponiveis INT NOT NULL DEFAULT 1,
    CHECK (quantidade >= 0),
    CHECK (disponiveis >= 0 AND disponiveis <= quantidade)
) ENGINE=InnoDB;

-- 3. Favoritos: cada usuario salva seus proprios livros.
CREATE TABLE tb_favoritos (
    id_usuario INT NOT NULL,
    id_livro INT NOT NULL,
    salvo_em DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id_usuario, id_livro),
    FOREIGN KEY (id_usuario) REFERENCES tb_usuarios(id_usuario) ON DELETE CASCADE,
    FOREIGN KEY (id_livro) REFERENCES tb_livros(id_livro) ON DELETE CASCADE
) ENGINE=InnoDB;

-- 4. Emprestimos: um registro por retirada de livro.
CREATE TABLE tb_emprestimos (
    id_emprestimo INT AUTO_INCREMENT PRIMARY KEY,
    id_usuario INT NOT NULL,
    id_livro INT NOT NULL,
    data_emprestimo DATE NOT NULL,
    data_prevista DATE NOT NULL,
    data_devolucao DATE DEFAULT NULL,
    FOREIGN KEY (id_usuario) REFERENCES tb_usuarios(id_usuario),
    FOREIGN KEY (id_livro) REFERENCES tb_livros(id_livro),
    CHECK (data_prevista >= data_emprestimo),
    CHECK (data_devolucao IS NULL OR data_devolucao >= data_emprestimo)
) ENGINE=InnoDB;

-- 5. Multas: uma multa opcional por emprestimo com devolucao atrasada.
CREATE TABLE tb_multas (
    id_multa INT AUTO_INCREMENT PRIMARY KEY,
    id_emprestimo INT NOT NULL UNIQUE,
    dias_atraso INT NOT NULL,
    valor DECIMAL(8,2) NOT NULL,
    paga BOOLEAN NOT NULL DEFAULT FALSE,
    data_pagamento DATE DEFAULT NULL,
    FOREIGN KEY (id_emprestimo) REFERENCES tb_emprestimos(id_emprestimo),
    CHECK (dias_atraso > 0),
    CHECK (valor >= 0),
    CHECK (
        (paga = FALSE AND data_pagamento IS NULL)
        OR (paga = TRUE AND data_pagamento IS NOT NULL)
    )
) ENGINE=InnoDB;

-- Dados ficticios para testar.
-- Hashes abaixo sao marcadores para demonstrar a estrutura, NAO permitem fazer login.
-- No futuro, o backend substituira esses valores por hashes bcrypt/Argon2 reais.
INSERT INTO tb_usuarios (nome, email, senha_hash, tipo) VALUES
('Ana Souza', 'ana.exemplo@email.com', 'HASH_DE_EXEMPLO_ANA', 'leitor'),
('Bruno Lima', 'bruno.exemplo@email.com', 'HASH_DE_EXEMPLO_BRUNO', 'leitor'),
('Carla Ribeiro', 'carla.exemplo@email.com', 'HASH_DE_EXEMPLO_CARLA', 'admin');

INSERT INTO tb_livros (titulo, autor, categoria, ano_publicacao, descricao, quantidade, disponiveis) VALUES
('Dom Casmurro', 'Machado de Assis', 'Romance', 1899, 'Historia narrada por Bentinho.', 3, 3),
('O Cortico', 'Aluisio Azevedo', 'Romance', 1890, 'Romance brasileiro ambientado em um cortico.', 2, 2),
('A Hora da Estrela', 'Clarice Lispector', 'Romance', 1977, 'Historia de Macabea.', 2, 2),
('Capitaes da Areia', 'Jorge Amado', 'Romance', 1937, 'Historia de um grupo de meninos em Salvador.', 1, 1),
('Vidas Secas', 'Graciliano Ramos', 'Romance', 1938, 'Historia de uma familia sertaneja.', 2, 2);

-- Emprestimo normal: prazo de 7 dias.
-- Usa transacao para nao diminuir o estoque se ocorrer algum erro.
DELIMITER $$

CREATE PROCEDURE emprestar_livro(IN p_usuario INT, IN p_livro INT)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    IF NOT EXISTS (SELECT 1 FROM tb_usuarios WHERE id_usuario = p_usuario) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Usuario nao encontrado';
    END IF;

    UPDATE tb_livros
    SET disponiveis = disponiveis - 1
    WHERE id_livro = p_livro AND disponiveis > 0;

    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Livro inexistente ou indisponivel';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM tb_emprestimos
        WHERE id_usuario = p_usuario
          AND id_livro = p_livro
          AND data_devolucao IS NULL
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Usuario ja esta com esse livro emprestado';
    END IF;

    INSERT INTO tb_emprestimos (
        id_usuario, id_livro, data_emprestimo, data_prevista
    ) VALUES (
        p_usuario, p_livro, CURDATE(), DATE_ADD(CURDATE(), INTERVAL 7 DAY)
    );

    COMMIT;
END $$

-- Devolucao: libera o exemplar e calcula multa de R$ 2,00 por dia,
-- somente se a devolucao ocorrer depois do prazo.
CREATE PROCEDURE devolver_livro(IN p_emprestimo INT)
BEGIN
    DECLARE v_livro INT DEFAULT NULL;
    DECLARE v_prevista DATE;
    DECLARE v_devolucao DATE;
    DECLARE v_dias INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT id_livro, data_prevista, data_devolucao
    INTO v_livro, v_prevista, v_devolucao
    FROM tb_emprestimos
    WHERE id_emprestimo = p_emprestimo
    FOR UPDATE;

    IF v_livro IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Emprestimo nao encontrado';
    END IF;

    IF v_devolucao IS NOT NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Esse livro ja foi devolvido';
    END IF;

    UPDATE tb_emprestimos
    SET data_devolucao = CURDATE()
    WHERE id_emprestimo = p_emprestimo;

    UPDATE tb_livros
    SET disponiveis = disponiveis + 1
    WHERE id_livro = v_livro;

    SET v_dias = DATEDIFF(CURDATE(), v_prevista);

    IF v_dias > 0 THEN
        INSERT INTO tb_multas (id_emprestimo, dias_atraso, valor)
        VALUES (p_emprestimo, v_dias, v_dias * 2.00);
    END IF;

    COMMIT;
END $$

DELIMITER ;

-- Depois de executar, abra uma nova aba e experimente:
-- SELECT * FROM tb_livros;
-- SELECT * FROM tb_usuarios;
-- CALL emprestar_livro(1, 1);
-- SELECT * FROM tb_emprestimos;
-- CALL devolver_livro(1);
-- SELECT * FROM tb_multas;
-- Consultas detalhadas e teste de multa em 02_testes.sql.
