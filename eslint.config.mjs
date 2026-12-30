const rules = { 'no-undef': 'error', 'no-unused-vars': 'error' };

export default [
  {
    files: ['api/**/*.js'],
    languageOptions: {
      sourceType: 'commonjs',
      globals: { console: 'readonly', process: 'readonly', fetch: 'readonly' },
    },
    rules,
  },
  {
    files: ['web/src/**/*.js'],
    languageOptions: {
      sourceType: 'script',
      globals: { document: 'readonly', fetch: 'readonly' },
    },
    rules,
  },
];
