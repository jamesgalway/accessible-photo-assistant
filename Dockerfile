FROM node:20-alpine

WORKDIR /app

COPY package.json ./
COPY server ./server

RUN mkdir -p /data && chown -R node:node /app /data

USER node

ENV HOST=0.0.0.0
ENV PORT=8794
ENV DATA_DIR=/data

EXPOSE 8794

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||8794)+'/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "server/main.mjs"]
