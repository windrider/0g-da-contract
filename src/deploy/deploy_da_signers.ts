import { DeployFunction } from "hardhat-deploy/types";
import { HardhatRuntimeEnvironment } from "hardhat/types";
import { CONTRACTS, deployDirectly } from "../utils/utils";

const deploy: DeployFunction = async function (hre: HardhatRuntimeEnvironment) {
    await deployDirectly(hre, CONTRACTS.DASigners);
    const signers = await hre.ethers.getContract(CONTRACTS.DASigners.name);
    console.log(`${CONTRACTS.DASigners.name} deployed at ${await signers.getAddress()}`);
};

deploy.tags = [CONTRACTS.DASigners.name, "prod"];
deploy.dependencies = [];
export default deploy;
