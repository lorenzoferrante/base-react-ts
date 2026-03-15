// Copyright (c) 2020 Gonzalo Müller Bravo.
module.exports = {
  rootDir: '../..',
  roots: [ 'src/main' ],
  transform: { '^.+\\.[tj]sx?$': 'ts-jest' },
  testRegex: '/___tests/.*\\.test\\.jsx?$',
  moduleFileExtensions: [ 'ts', 'tsx', 'js', 'jsx', 'json', 'node' ],
  moduleNameMapper: {
    '\\.css$': '<rootDir>/config/test/cssMapper.js',
    '\\.svg$': '<rootDir>/config/test/svgMapper.js'
  },
  setupFiles: [ '<rootDir>/config/test/setupEnvironment.js' ],
  setupFilesAfterEnv: [ 'jest-enzyme' ],
  testEnvironment: 'enzyme',
  globals: {
    'ts-jest': {
      tsConfig: 'config/test/tsconfig.jest.json',
    }
  },
  collectCoverage: true,
  collectCoverageFrom: [
    'src/main/**/!(*.d).+(ts|tsx)'
  ],
  coverageDirectory: 'build/reports/coverage',
  coverageReporters: [
    'lcov',
    'text',
    'text-summary'
  ],
  coverageThreshold: {
    global: {
      branches: 15, // UI-heavy app coverage is tracked, but not gated at demo thresholds
      functions: 20,
      lines: 20,
      statements: 20
    }
  }
}
