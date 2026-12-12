import { defineConfig } from 'vite'

// GitHub Pages serves this project from /kopay-games/.
// Local development continues to use the root path.
export default defineConfig({
  base: process.env.GITHUB_ACTIONS ? '/kopay-games/' : '/'
})
