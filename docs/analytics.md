# Usage analytics

hither.unreasonablypopular.com sends anonymous usage events (site ID `hither-site`) to William's own Cloudflare Worker at `i.unreasonablypopular.com`. No cookies, nothing stored on the device unless the visitor picks a language or opts out, no IP addresses, no free text. Global Privacy Control, localhost and automated browsers send nothing. The opt-out links are in the site's Privacy section.

The Hither app sends nothing.

| Event | When it fires | Properties |
| --- | --- | --- |
| `page_view` | A page loads | path, title, width class, referrer host, UTM |
| `page_leave` | The visitor leaves or hides the page | visible time (ms), scroll depth bucket |
| `download_click` | Any "Download" or `Hither.dmg` link is clicked | placement: `nav`, `hero`, `install` |
| `outbound_click` | Any link to another site is clicked (including the downloads, which go to GitHub) | host |

Country, region, browser, OS and device class are added by the Worker from the request; the site does not send them. There are no App Store or Play links, so no `store_click`.
