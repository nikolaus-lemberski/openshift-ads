package com.parasol.app;

import io.quarkus.test.junit.QuarkusTest;
import org.junit.jupiter.api.Test;

import static io.restassured.RestAssured.given;
import static org.hamcrest.CoreMatchers.is;

@QuarkusTest
class GreetingResourceTest {

    @Test
    void hello() {
        given().queryParam("name", "Parasol")
                .when().get("/api/hello")
                .then().statusCode(200).body(is("Hello Parasol!"));
    }

    @Test
    void info() {
        given().when().get("/api/info")
                .then().statusCode(200).body("application", is("${{ values.name }}"));
    }
}
