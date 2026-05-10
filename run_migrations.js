const { Client } = require('pg');
const fs = require('fs');
const path = require('path');

const DATABASE_URL = process.argv[2];

if (!DATABASE_URL) {
  console.error('Usage: node run_migrations.js "postgresql://postgres:PASSWORD@db.xxx.supabase.co:5432/postgres"');
  process.exit(1);
}

const MIGRATIONS = [
  '001_schemas.sql',
  '002_bronze.sql',
  '003_silver_mvp.sql',
  '004_silver_full.sql',
  '005_gold_mvp.sql',
  '006_gold_full.sql',
  '007_rls.sql',
  '008_seed_dim_date.sql',
];

async function run() {
  const client = new Client({
    connectionString: DATABASE_URL,
    ssl: { rejectUnauthorized: false },
  });

  await client.connect();
  console.log('Connected to Supabase.\n');

  for (const file of MIGRATIONS) {
    const filePath = path.join(__dirname, 'migrations', file);
    const sql = fs.readFileSync(filePath, 'utf8');
    process.stdout.write(`Running ${file}...`);
    try {
      await client.query(sql);
      console.log(' OK');
    } catch (err) {
      console.log(' FAILED');
      console.error(`  Error: ${err.message}`);
      await client.end();
      process.exit(1);
    }
  }

  console.log('\nAll migrations completed successfully.');
  await client.end();
}

run().catch(err => {
  console.error('Fatal:', err.message);
  process.exit(1);
});
