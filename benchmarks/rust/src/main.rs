use axum::{routing::get, Json, Router};
use serde_json::{json, Value};

async fn cpu() -> Json<Value> {
    let mut count = 0;
    for value in 2..=20000 {
        let mut prime = true;
        let mut divisor = 2;
        while divisor * divisor <= value {
            if value % divisor == 0 { prime = false; break; }
            divisor += 1;
        }
        if prime { count += 1; }
    }
    Json(json!({"primes": count}))
}

fn main() {
    let workers: usize = std::env::var("HTTP_WORKERS").unwrap_or("2".into()).parse().unwrap();
    let port = std::env::var("PORT").unwrap_or("18090".into());
    let runtime = tokio::runtime::Builder::new_multi_thread().worker_threads(workers).enable_all().build().unwrap();
    runtime.block_on(async {
        let app = Router::new()
            .route("/up", get(|| async { Json(json!({"status": "ok"})) }))
            .route("/json", get(|| async { Json(json!({"message": "Hello, world!", "items": [1,2,3]})) }))
            .route("/cpu", get(cpu));
        let listener = tokio::net::TcpListener::bind(format!("127.0.0.1:{}", port)).await.unwrap();
        axum::serve(listener, app).await.unwrap();
    });
}
