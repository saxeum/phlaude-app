import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// base: '/' — the app is served from the root of its hostname (an S3 origin
// behind CloudFront), not from a versioned CDN path.
export default defineConfig({
  plugins: [react()],
  base: '/',
  build: {
    outDir: 'dist',
    assetsDir: 'assets'
  },
  // Dev only: the API is same-origin in production, so the app always calls
  // /customers; here the proxy stands in for the CloudFront behaviour.
  server: {
    port: 5173,
    proxy: { '/customers': 'http://localhost:8080' }
  },
  test: {
    environment: 'jsdom',
    setupFiles: './src/setup.js'
  }
})
