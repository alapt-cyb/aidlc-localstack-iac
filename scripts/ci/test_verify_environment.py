"""Unit tests for the EC2 verification checks (no AWS needed)."""
import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).parent))
import verify_environment as v


class Fake(v.Aws):
    def __init__(self, answers):
        self.answers = answers
    def call(self, *args):
        key = args[1] if args[0] == "ec2" else args[0]
        r = self.answers.get(key)
        return (True, r) if r is not None else (False, "InvalidID.NotFound")


def passed(rs): return all(r["pass"] for r in rs)
def named(rs, n): return next(r for r in rs if r["check"] == n)


class Ec2Checks(unittest.TestCase):
    def test_vpc(self):
        a = Fake({"describe-vpcs": {"Vpcs": [{"State": "available", "CidrBlock": "10.0.0.0/16", "Tags": [{"Key": "Name", "Value": "sandbox-vpc"}]}]}})
        self.assertTrue(passed(v.check_ec2_vpc(a, {"id": "vpc-1", "expect": {"cidr_block": "10.0.0.0/16", "name": "sandbox-vpc"}})))
        self.assertFalse(passed(v.check_ec2_vpc(a, {"id": "vpc-1", "expect": {"cidr_block": "10.1.0.0/16"}})))
        self.assertFalse(passed(v.check_ec2_vpc(Fake({}), {"id": "vpc-x", "expect": {}})))

    def test_subnet(self):
        a = Fake({"describe-subnets": {"Subnets": [{"State": "available", "VpcId": "vpc-1", "CidrBlock": "10.0.1.0/24", "MapPublicIpOnLaunch": False}]}})
        e = {"vpc_id": "vpc-1", "cidr_block": "10.0.1.0/24", "map_public_ip_on_launch": False}
        self.assertTrue(passed(v.check_ec2_subnet(a, {"id": "s", "expect": e})))
        self.assertFalse(passed(v.check_ec2_subnet(a, {"id": "s", "expect": dict(e, map_public_ip_on_launch=True)})))

    def sg(self, extra=()):
        perms = [{"IpProtocol": "tcp", "FromPort": 8080, "ToPort": 8080, "IpRanges": [{"CidrIp": "10.0.0.0/16"}], "Ipv6Ranges": []}, *extra]
        return Fake({"describe-security-groups": {"SecurityGroups": [{"VpcId": "vpc-1", "IpPermissions": perms}]}})

    def test_security_group_exact_rule_set(self):
        exp = {"vpc_id": "vpc-1", "ingress": [{"protocol": "tcp", "from_port": 8080, "to_port": 8080, "cidr": "10.0.0.0/16"}]}
        self.assertTrue(passed(v.check_ec2_security_group(self.sg(), {"id": "sg", "expect": exp})))
        extra = {"IpProtocol": "-1", "IpRanges": [{"CidrIp": "0.0.0.0/0"}], "Ipv6Ranges": []}
        self.assertFalse(passed(v.check_ec2_security_group(self.sg([extra]), {"id": "sg", "expect": exp})))

    def inst(self, **kw):
        i = {"State": {"Name": "running"}, "InstanceType": "t3.micro", "SubnetId": "s", "SecurityGroups": [{"GroupId": "sg"}],
             "RootDeviceName": "/dev/xvda", "BlockDeviceMappings": [{"DeviceName": "/dev/xvda", "Ebs": {"VolumeId": "vol-1"}}]}
        i.update(kw)
        return Fake({"describe-instances": {"Reservations": [{"Instances": [i]}]}, "describe-volumes": {"Volumes": [{"Encrypted": True}]}})

    EXP = {"instance_type": "t3.micro", "subnet_id": "s", "security_group_ids": ["sg"], "no_public_ip": True, "root_volume_encrypted": True}

    def test_instance_ok(self):
        self.assertTrue(passed(v.check_ec2_instance(self.inst(), {"id": "i", "expect": self.EXP})))

    def test_instance_failures(self):
        self.assertFalse(passed(v.check_ec2_instance(self.inst(State={"Name": "pending"}), {"id": "i", "expect": self.EXP})))
        self.assertFalse(passed(v.check_ec2_instance(self.inst(PublicIpAddress="1.2.3.4"), {"id": "i", "expect": self.EXP})))
        self.assertFalse(passed(v.check_ec2_instance(self.inst(SubnetId="other"), {"id": "i", "expect": self.EXP})))
        a = self.inst(); a.answers["describe-volumes"] = {"Volumes": [{"Encrypted": False}]}
        self.assertFalse(passed(v.check_ec2_instance(a, {"id": "i", "expect": self.EXP})))

    def test_registered(self):
        for t in ("ec2_vpc", "ec2_subnet", "ec2_security_group", "ec2_instance"):
            self.assertIn(t, v.CHECKS)


if __name__ == "__main__":
    unittest.main()
