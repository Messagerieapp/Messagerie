FROM python:3.12-alpine
WORKDIR /app
COPY lecteur.py .
EXPOSE 8096
USER nobody
CMD ["python", "-u", "lecteur.py"]
