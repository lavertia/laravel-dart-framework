<?php
declare(strict_types=1);
header('Content-Type: application/json');
$path = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
if ($path === '/up') {
    echo json_encode(['status' => 'ok'], JSON_THROW_ON_ERROR);
} elseif ($path === '/json') {
    echo json_encode(['message' => 'Hello, world!', 'items' => [1, 2, 3]], JSON_THROW_ON_ERROR);
} elseif ($path === '/cpu') {
    $count = 0;
    for ($value = 2; $value <= 20000; $value++) {
        $prime = true;
        for ($divisor = 2; $divisor * $divisor <= $value; $divisor++) {
            if ($value % $divisor === 0) { $prime = false; break; }
        }
        if ($prime) { $count++; }
    }
    echo json_encode(['primes' => $count], JSON_THROW_ON_ERROR);
} else {
    http_response_code(404);
    echo '{}';
}
