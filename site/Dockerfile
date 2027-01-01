FROM node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f AS content
WORKDIR /site
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts --no-audit --no-fund
COPY build.mjs platforms.mjs template.html content.md manual.md ./
COPY guide/ ./guide/
COPY art/riverside.webp ./art/
RUN node build.mjs

FROM nginx:alpine@sha256:25a0ee122bb000ec1286aa01f6dd34c8e01fb1a2c730e723398c513093cdc2c8
COPY nginx.conf /etc/nginx/nginx.conf
COPY --from=content /site/dist/index.html /srv/buddhamail/index.html
COPY dist/main.js dist/packages.js dist/style.css dist/icon.png dist/stillness.png dist/tea.png dist/mist.png dist/bonsai.png /srv/buddhamail/
RUN chmod 755 /srv/buddhamail && chmod 644 /srv/buddhamail/* && \
    grep -Fq 'https://github.com/adrianchatto/lumen-mail/releases/download/' /srv/buddhamail/packages.js
USER nginx
EXPOSE 8080
ENTRYPOINT ["nginx", "-g", "daemon off;"]
