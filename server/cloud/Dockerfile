FROM python:3.12-alpine
WORKDIR /app
COPY cloud.py .
ENV PORT=8095 SYNAPSE_URL=http://synapse:8008 MEDIA_DIR=/media DATA_DIR=/data
EXPOSE 8095
# l'utilisateur qui peut lire la médiathèque de Synapse est choisi dans le compose (user:)
CMD ["python", "-u", "cloud.py"]
