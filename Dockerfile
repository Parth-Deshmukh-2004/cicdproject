FROM nginx:alpine
COPY neon-login.html /usr/share/nginx/html/index.html
EXPOSE 80
