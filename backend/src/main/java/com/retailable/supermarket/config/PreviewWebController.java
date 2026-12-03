package com.retailable.supermarket.config;

import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Controller;
import org.springframework.web.bind.annotation.GetMapping;

@Controller
@Profile("preview")
public class PreviewWebController {
    @GetMapping({"/", "/login", "/register", "/dashboard", "/catalog", "/suppliers",
            "/purchases", "/inventory", "/pos", "/orders", "/system", "/profile"})
    public String index() {
        return "forward:/index.html";
    }
}
