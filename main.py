from fastapi import FastAPI, HTTPException
from pydantic import BaseModel
from typing import Optional
import os
import httpx
from dotenv import load_dotenv

# Load environment variables
load_dotenv()

app = FastAPI(
    title="MLOps Sentiment Analysis API",
    description="Serverless ML API using Groq LLM",
    version="1.0.0"
)

# Request model
class SentimentRequest(BaseModel):
    text: str

# Response model
class SentimentResponse(BaseModel):
    text: str
    sentiment: str
    confidence: Optional[str] = None
    length: int

# Health check
@app.get("/")
def root():
    return {
        "message": "MLOps Sentiment Analysis API is live!",
        "status": "healthy",
        "endpoints": ["POST /predict", "GET /health"]
    }

@app.get("/health")
def health():
    return {"status": "healthy", "service": "sentiment-analysis"}

# ML Prediction endpoint using Groq
@app.post("/predict", response_model=SentimentResponse)
async def predict_sentiment(request: SentimentRequest):
    """
    Analyze sentiment of input text using Groq LLM
    """
    if not request.text:
        raise HTTPException(status_code=400, detail="Text cannot be empty")
    
    api_key = os.getenv("GROQ_API_KEY")
    
    if not api_key:
        # Fallback rule-based sentiment (for demo if no API key)
        return fallback_sentiment(request.text)
    
    try:
        async with httpx.AsyncClient(timeout=30.0) as client:
            response = await client.post(
                "https://api.groq.com/openai/v1/chat/completions",
                headers={
                    "Authorization": f"Bearer {api_key}",
                    "Content-Type": "application/json"
                },
                json={
                    "model": "llama3-8b-8192",
                    "messages": [
                        {
                            "role": "system",
                            "content": "You are a sentiment analyzer. Respond with ONLY one word: POSITIVE, NEGATIVE, or NEUTRAL."
                        },
                        {
                            "role": "user",
                            "content": f"Analyze sentiment: {request.text}"
                        }
                    ],
                    "temperature": 0
                }
            )
            
            if response.status_code == 200:
                result = response.json()
                sentiment = result["choices"][0]["message"]["content"].strip().upper()
                return SentimentResponse(
                    text=request.text,
                    sentiment=sentiment,
                    confidence="high",
                    length=len(request.text)
                )
            else:
                return fallback_sentiment(request.text)
                
    except Exception as e:
        return fallback_sentiment(request.text)

def fallback_sentiment(text: str) -> SentimentResponse:
    """Rule-based fallback sentiment analyzer"""
    text_lower = text.lower()
    positive_words = ["good", "great", "awesome", "excellent", "happy", "love", "amazing"]
    negative_words = ["bad", "terrible", "awful", "hate", "sad", "angry", "horrible"]
    
    pos_count = sum(1 for word in positive_words if word in text_lower)
    neg_count = sum(1 for word in negative_words if word in text_lower)
    
    if pos_count > neg_count:
        sentiment = "POSITIVE"
    elif neg_count > pos_count:
        sentiment = "NEGATIVE"
    else:
        sentiment = "NEUTRAL"
    
    return SentimentResponse(
        text=text,
        sentiment=sentiment,
        confidence="medium (fallback)",
        length=len(text)
    )

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000)
