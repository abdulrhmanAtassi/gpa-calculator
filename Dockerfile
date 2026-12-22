FROM public.ecr.aws/docker/library/python:3.11-slim
WORKDIR /app

# Install dependencies first. Docker reuses this layer until they change.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py web.py ./
COPY templates ./templates

# Run the website as an ordinary user, not as root.
RUN useradd --create-home student
USER student
EXPOSE 8000

# Docker calls /health every 30 seconds. "docker ps" shows the result.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://localhost:8000/health', timeout=3)"]

CMD ["gunicorn", "--bind", "0.0.0.0:8000", "web:application"]
