import sys
import os
from mangum import Mangum
from main import app

# Mangum adapter for FastAPI on Lambda
handler = Mangum(app)
