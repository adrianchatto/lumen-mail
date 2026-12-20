FROM nginx:alpine@sha256:25a0ee122bb000ec1286aa01f6dd34c8e01fb1a2c730e723398c513093cdc2c8
COPY nginx.conf /etc/nginx/nginx.conf
COPY dist/index.html dist/main.js dist/packages.js dist/style.css dist/icon.png dist/stillness.png dist/tea.png dist/mist.png dist/bonsai.png /srv/buddhamail/
RUN chmod 755 /srv/buddhamail && chmod 644 /srv/buddhamail/* && \
    grep -Fq 'https://github.com/adrianchatto/lumen-mail/releases/download/' /srv/buddhamail/packages.js
USER nginx
EXPOSE 8080
ENTRYPOINT ["nginx", "-g", "daemon off;"]
