from rest_framework import viewsets
from drf_spectacular.utils import extend_schema, extend_schema_view

from servers.models import Server, Metric, Incident
from servers.api.serializers import (
    ServerSerializer,
    MetricSerializer,
    IncidentSerializer,
)

@extend_schema_view(
    list=extend_schema(
        description="Endpoint for listing monitored servers. Deployment update validation."
    )
)

class ServerViewSet(viewsets.ModelViewSet):
    queryset = Server.objects.all()
    serializer_class = ServerSerializer

class MetricViewSet(viewsets.ModelViewSet):
    queryset = Metric.objects.all()
    serializer_class = MetricSerializer

class IncidentViewSet(viewsets.ModelViewSet):
    queryset = Incident.objects.all()
    serializer_class = IncidentSerializer
