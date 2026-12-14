const field = document.querySelector("#query");
const matches = document.querySelector("#matches");
const fold = text => text.normalize("NFD").replace(/\p{Mark}/gu, "").toLowerCase().trim();
const places = Array.from(document.querySelectorAll("#directory details"), place => ({
  place, name: fold(place.querySelector("summary").textContent),
}));
function filter() {
  const query = fold(field.value);
  let count = 0;
  for (const { place, name } of places) {
    place.hidden = !name.includes(query) && place.id.toLowerCase() !== query;
    if (!place.hidden) count++;
  }
  matches.textContent = count ? count + (count === 1 ? " country" : " countries") : "No match. Try another spelling.";
}
function showCountry() {
  const place = document.getElementById(location.hash.slice(1));
  if (!place?.matches("#directory details")) return;
  field.value = "";
  filter();
  place.open = true;
  place.scrollIntoView();
}
document.querySelector("#lookup").hidden = false;
field.addEventListener("input", filter);
window.addEventListener("hashchange", showCountry);
filter();
showCountry();
