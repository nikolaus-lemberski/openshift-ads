package com.parasol.app;

import jakarta.ws.rs.GET;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.Produces;
import jakarta.ws.rs.core.MediaType;
import org.eclipse.microprofile.config.inject.ConfigProperty;

@Path("/api/info")
@Produces(MediaType.APPLICATION_JSON)
public class InfoResource {

    public record Info(String application, String version, String environment) {
    }

    @ConfigProperty(name = "app.name")
    String application;

    @ConfigProperty(name = "app.version")
    String version;

    @ConfigProperty(name = "app.environment")
    String environment;

    @GET
    public Info info() {
        return new Info(application, version, environment);
    }
}
