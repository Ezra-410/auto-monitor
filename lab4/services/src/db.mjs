import pg from "pg";
export const pool = new pg.Pool({
  host: process.env.PGHOST || "db.conote-data",
  port: 5432,
  user: process.env.POSTGRES_USER,
  password: process.env.POSTGRES_PASSWORD,
  database: process.env.POSTGRES_DB,
  max: 5,
  connectionTimeoutMillis: 3000,
});
