import { DeployFunction } from "hardhat-deploy/types";
import { HardhatRuntimeEnvironment } from "hardhat/types";
import * as fs from "fs";
import * as path from "path";
import { CONTRACTS, deployInBeaconProxy, getTypedContract } from "../utils/utils";

function writeDeploymentAddresses(
    network: string,
    daSignersAddress: string,
    daEntranceAddress: string
) {
    const dir = path.join(__dirname, "../../deployments", network);
    fs.mkdirSync(dir, { recursive: true });

    const jsonPath = path.join(dir, "da-addresses.json");
    const envPath = path.join(dir, "da-addresses.env");
    const payload = {
        DASigners: daSignersAddress,
        DAEntrance: daEntranceAddress,
        network,
        updatedAt: new Date().toISOString(),
    };

    fs.writeFileSync(jsonPath, JSON.stringify(payload, null, 2) + "\n");
    fs.writeFileSync(
        envPath,
        `DASIGNERS_ADDRESS=${daSignersAddress}\nDA_ENTRANCE_ADDRESS=${daEntranceAddress}\n`
    );
    console.log(`Wrote ${jsonPath}`);
    console.log(`Wrote ${envPath}`);
}

const deploy: DeployFunction = async function (hre: HardhatRuntimeEnvironment) {
    const signersDeployment = await hre.deployments.get(CONTRACTS.DASigners.name);
    const daSignersAddress = signersDeployment.address;

    await deployInBeaconProxy(hre, CONTRACTS.DAEntrance);

    const entrance_ = await getTypedContract(hre, CONTRACTS.DAEntrance);

    console.log(`initializing ${CONTRACTS.DAEntrance.name} with DASigners ${daSignersAddress}..`);
    if (!(await entrance_.initialized())) {
        try {
            await (await entrance_.initialize(daSignersAddress)).wait();
        } catch (error) {
            if (!(await entrance_.initialized())) {
                throw error;
            }
            console.log(
                "initialize receipt reported failure but contract is initialized; continuing"
            );
        }
    }

    const onChainSigners = await entrance_.daSigners();
    if (onChainSigners.toLowerCase() !== daSignersAddress.toLowerCase()) {
        throw new Error(
            `DAEntrance daSigners mismatch: on-chain ${onChainSigners}, expected ${daSignersAddress}`
        );
    }

    if ((await entrance_.samplePeriod()) !== 10n) {
        throw new Error("DAEntrance samplePeriod must be 10 after initialize");
    }

    const daEntranceAddress = await entrance_.getAddress();
    writeDeploymentAddresses(hre.network.name, daSignersAddress, daEntranceAddress);

    console.log(`DASigners:  ${daSignersAddress}`);
    console.log(`DAEntrance: ${daEntranceAddress}`);
};

deploy.tags = [CONTRACTS.DAEntrance.name, "prod"];
deploy.dependencies = [CONTRACTS.DASigners.name];
export default deploy;
