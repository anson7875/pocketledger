/** @type {import('tailwindcss').Config} */
module.exports = {
  darkMode: "class",
  content: [
    "./src/pocketledger/templates/**/*.html",
    "./src/pocketledger/web/**/*.py",
    "./src/pocketledger/static/js/**/*.js"
  ],
  theme: {
    extend: {}
  },
  plugins: []
};
