-- CacheLab schema
-- D10 会补齐 7 张表的完整定义。这里先放最小可用版本，
-- 让 docker compose 的 ./experiments/schema.sql 挂载点在 D01 就能成立。
--
-- 注意：如果这个文件不存在，Docker 会把挂载路径当成目录创建，
-- mysql 容器的 initdb 脚本静默不执行，之后建表全部失败且看不出原因。

CREATE DATABASE IF NOT EXISTS cachelab
  DEFAULT CHARACTER SET utf8mb4
  DEFAULT COLLATE utf8mb4_0900_ai_ci;

USE cachelab;

-- 占位表，D10 替换为完整定义
CREATE TABLE IF NOT EXISTS schema_placeholder (
  id   TINYINT      NOT NULL PRIMARY KEY,
  note VARCHAR(64)  NOT NULL
) ENGINE=InnoDB;

INSERT IGNORE INTO schema_placeholder (id, note) VALUES (1, 'D01 placeholder, replaced on D10');