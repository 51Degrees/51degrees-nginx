<?php
    /**
     * Prints the headers of the request it receives. Run it behind Nginx,
     * through FastCGI or a proxy, with one of the examples' configurations to
     * see the headers that the 51Degrees module adds to the request.
     */
    $headers = apache_request_headers();

    foreach ($headers as $header => $value) {
        echo "$header: $value <br />\n";
    }
?>
<hr />
<h3>Find out more</h3>
<ul>
    <li>The engine this example uses: <a href="https://github.com/51Degrees/51degrees-cxx">https://github.com/51Degrees/51degrees-cxx</a></li>
    <li>The NGINX module: <a href="https://github.com/51Degrees/51degrees-nginx">https://github.com/51Degrees/51degrees-nginx</a></li>
    <li><a href="https://51degrees.com/device-detection?utm_source=code&utm_medium=example&utm_campaign=51degrees-nginx&utm_content=examples-example.php&utm_term=device-detection">Device detection</a></li>
    <li><a href="https://51degrees.com/pricing?utm_source=code&utm_medium=example&utm_campaign=51degrees-nginx&utm_content=examples-example.php&utm_term=pricing">Data files and pricing</a></li>
</ul>
