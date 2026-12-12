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
  // Dev only: the API is same-origin in production; here the proxy stands in for
  // the CloudFront behaviour that routes these paths to the ALB.
  server: {
    port: 5173,
    proxy: Object.fromEntries(
      // Every non-asset path the SPA calls. X-Forwarded-Host/Proto make Spring
      // build the OAuth redirect_uri and cookie attributes for the *vite* origin
      // (:5173), not :8080 (application.yaml sets forward-headers-strategy:
      // framework), so login lands back on vite and the flow stays same-origin.
      // A new API path must be added here or vite answers with its HTML fallback.
      ['/customers', '/me', '/session', '/tenants', '/logout', '/login', '/oauth2', '/actuator']
        .map((path) => [path, {
          target: 'http://localhost:8080',
          headers: { 'X-Forwarded-Host': 'localhost:5173', 'X-Forwarded-Proto': 'http' }
        }])
    )
  },
  test: {
    environment: 'jsdom',
    setupFiles: './src/setup.js'
  }
})
