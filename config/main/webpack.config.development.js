// Copyright (c) 2020 Gonzalo Müller Bravo.
const path = require('path')

const merge = require('webpack-merge')

const common = require('./webpack.config.common')

module.exports = merge(common.config, {
  mode: 'development',
  devServer: {
    disableHostCheck: true,
    host: '0.0.0.0',
    proxy: {
      '/api': {
        target: 'http://localhost:3080',
        proxyTimeout: 1000 * 60 * 60 * 4,
        timeout: 1000 * 60 * 60 * 4
      }
    }
  },
  output: {
    path: path.join(__dirname, '../../build/dev/www')
  },
  plugins: [
    common.assets([
      {
        from: './node_modules/bulma/css/bulma.css', to: 'bulma.css'
      }, {
        from: './node_modules/bulma/css/bulma.css.map'
      }
    ]),
    common.html({
      templateParameters: {
        development: true
      }
    }),
    common.constants('development')
  ],
  devtool: 'inline-source-map'
})
