.PHONY: help up down logs watch lint run-local clean

help:
	@echo "OAuth Token Cache Demo - Available Commands:"
	@echo ""
	@echo "  make up         - Start the demo (Redpanda Connect in Docker)"
	@echo "  make watch      - Tail only the token-flow log lines (Ctrl+C to exit)"
	@echo "  make stats      - Show requests served vs REAL IdP hits (the dedupe payoff)"
	@echo "  make logs       - Tail all Connect logs (Ctrl+C to exit)"
	@echo "  make down       - Stop the demo"
	@echo "  make clean      - Stop and remove the container"
	@echo ""
	@echo "  make lint       - Lint the stream configs (needs host rpk)"
	@echo "  make run-local  - Run without Docker via host rpk connect"
	@echo ""
	@echo "Workflow:"
	@echo "  1. make up"
	@echo "  2. make stats   (watch consumer_requests_total climb while idp_mint_total barely moves)"
	@echo "  3. make watch   (see one pod-local token reused; ~one refetch per 401/eviction)"
	@echo "  4. make clean"
	@echo ""
	@echo "Endpoints:  Connect metrics http://localhost:4195/metrics   mock IdP http://localhost:4196/token"

up:
	@echo "Starting OAuth token cache demo..."
	docker compose up -d
	@echo ""
	@echo "✅ Started. See the payoff with: make stats   (then: make watch)"
	@echo "   (per-pod cache: many requests, few real IdP hits; ~one refetch per eviction)"

down:
	docker compose stop

logs:
	docker compose logs -f connect

# Show just the interesting lines: the IdP issuing, the refresher writing, and both
# consumers reading - so you can see one token reused across pipelines.
watch:
	@echo "Watching token flow (Ctrl+C to exit)..."
	@docker compose logs -f connect 2>&1 | grep --line-buffered -E "IdP HIT|EVICTED token|request served with token=tok"

# The headline number: requests served vs how many times we actually hit the IdP.
stats:
	@echo "Requests served vs REAL IdP hits (the dedupe payoff):"
	@curl -s http://localhost:4195/metrics 2>/dev/null | grep -E '^(consumer_requests_total|idp_mint_total)' || echo "  (is it up? try: make up)"

lint:
	rpk connect lint ./config/streams/*.yaml

run-local:
	rpk connect streams --resources config/resources.yaml ./config/streams/

clean:
	@echo "Stopping and removing the demo container..."
	docker compose down -v
	@echo "✅ Cleanup complete!"
