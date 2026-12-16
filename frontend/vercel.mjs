const configuredOrigin = process.env.RENDER_BACKEND_URL?.trim()

function backendOrigin(value) {
  const url = new URL(value)

  if (url.protocol !== 'https:' || url.origin !== value.replace(/\/$/, '')) {
    throw new Error('RENDER_BACKEND_URL must be an HTTPS origin without a path')
  }

  return url.origin
}

const backend = configuredOrigin && backendOrigin(configuredOrigin)

export const config = {
  framework: 'vite',
  rewrites: [
    ...(backend ? [
      { source: '/api/:path*', destination: `${backend}/api/:path*` },
    ] : []),
    // Never serve the SPA for API or static-file requests.
    { source: '/((?!api(?:/|$)|.*\\.[^/]+$).*)', destination: '/index.html' },
  ],
}
