resource "cloudflare_dns_record" "domain_name" {
  zone_id = local.cloudflare.zone_id
  name    = "${local.cloudflare.subdomain}.${local.cloudflare.domain}"
  content = local.haproxy.public_ip
  type    = "A"
  proxied = true
  ttl     = 1 # auto
}

locals {
  flat_cnames = flatten([
    for cname in local.cloudflare.cnames : {
      name  = "${local.cloudflare.subdomain}.${local.cloudflare.domain}-${cname}"
      cname = cname
    }
  ])
}

resource "cloudflare_dns_record" "cname" {
  for_each = {
    for name, cname in local.flat_cnames : cname.name => cname
  }
  zone_id = local.cloudflare.zone_id
  name    = "${each.value.cname}.${local.cloudflare.domain}"
  content = "${local.cloudflare.subdomain}.${local.cloudflare.domain}"
  type    = "CNAME"
  proxied = true
  ttl     = 1 # auto
}
