FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY server.py oauth.py mail_tools.py ./
RUN mkdir -p /data && chown nobody /data
ENV PORT=8090 SYNAPSE_URL=http://synapse:8008
EXPOSE 8090
USER nobody
CMD ["python", "server.py"]
