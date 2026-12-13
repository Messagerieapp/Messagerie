FROM python:3.12-alpine
WORKDIR /app
# psql : vérifier dans la base de Synapse (lecture) qui a envoyé un fichier avant d'en faire un lien public
RUN apk add --no-cache postgresql-client
COPY cloud.py .
# dossier des liens, inscriptible par l'utilisateur non root choisi dans le compose
RUN mkdir -p /data && chmod 777 /data
ENV PORT=8095 SYNAPSE_URL=http://synapse:8008 MEDIA_DIR=/media DATA_DIR=/data
EXPOSE 8095
# l'utilisateur qui peut lire la médiathèque de Synapse est choisi dans le compose (user:)
CMD ["python", "-u", "cloud.py"]
