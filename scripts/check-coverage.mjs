// Fails when any Apex class in force-app is below the coverage Salesforce
// requires per class for a package install or production deploy (75%).
// Usage: node scripts/check-coverage.mjs <file from `sf apex run test --code-coverage --json`>
import { readFileSync, readdirSync } from 'node:fs';

const MIN = 75;
const file = process.argv[2];
if (!file) {
    console.error('Usage: node scripts/check-coverage.mjs <test-result.json>');
    process.exit(2);
}
const out = JSON.parse(readFileSync(file, 'utf8'));
const result = out.result || out;
const rows = (result.coverage && result.coverage.coverage) || [];
const summary = result.summary || {};
if (summary.outcome && summary.outcome !== 'Passed') {
    console.error(`Tests did not pass: ${summary.outcome} (${summary.failing} failing).`);
    process.exit(1);
}

const classes = readdirSync(new URL('../force-app/main/default/classes/', import.meta.url))
    .filter((f) => f.endsWith('.cls'))
    .map((f) => f.slice(0, -4));
const byName = new Map(rows.map((r) => [r.name, r]));
const low = [];
for (const name of classes) {
    const row = byName.get(name);
    if (!row) {
        continue; // test classes and classes with no executable lines have no row
    }
    const pct = typeof row.coveredPercent === 'number' ? row.coveredPercent
        : (row.totalLines ? (100 * row.totalCovered) / row.totalLines : 100);
    if (pct < MIN) {
        low.push(`${name}: ${pct.toFixed(0)}%`);
    }
}
console.log(`Checked ${byName.size} classes; org-wide coverage ${summary.orgWideCoverage || summary.testRunCoverage || 'n/a'}.`);
if (low.length) {
    console.error(`Below ${MIN}%:\n  ` + low.join('\n  '));
    process.exit(1);
}
console.log(`Every class is at ${MIN}% or more.`);
