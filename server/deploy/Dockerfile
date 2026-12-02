FROM python:3.12-slim
WORKDIR /srv
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY deployeur.py .
ENV PORT=8095
EXPOSE 8095
CMD ["python", "-u", "deployeur.py"]
