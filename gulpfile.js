const { exec } = require('child_process');
const util = require('util');
const fs = require('fs');

const execPromise = util.promisify(exec);

const packageJson = JSON.parse(
    fs.readFileSync('./package.json', 'utf8')
);

const releaseFilename =
    `${packageJson.name}-v${packageJson.version}.kpz`;

async function build() {
    console.log(`Building ${releaseFilename}`);

    await execPromise('rm -rf dist');
    await execPromise('mkdir -p dist');

    try {
        await execPromise('cp -r Koha dist/.');

        await execPromise(`rm -f "${releaseFilename}"`);

        await execPromise(
            `cd dist && zip -r "../${releaseFilename}" ./Koha`
        );

        console.log(`Created ${releaseFilename}`);
    } finally {
        await execPromise('rm -rf dist');
    }
}

exports.build = build;
